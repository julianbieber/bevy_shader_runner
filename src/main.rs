//! Runs one fragment shader and shows its picture live, next to sliders that feed it values.

use std::path::PathBuf;
use std::sync::OnceLock;
#[cfg(not(target_arch = "wasm32"))]
mod pixelflut;
mod ui;

use bevy::{
    camera::{RenderTarget, ScalingMode, visibility::RenderLayers},
    prelude::*,
    render::render_resource::{AsBindGroup, TextureFormat},
    sprite::SpriteAlphaMode,
    sprite_render::{Material2d, Material2dPlugin},
};

use clap::Parser;

use crate::ui::{SliderState, UiPlugin, read_slider_state};

#[derive(Parser)]
struct Opt {
    #[arg(long, help = "Path to the shader file")]
    shader: String,
    #[arg(
        long,
        value_name = "WIDTHxHEIGHT",
        value_parser = parse_size,
        help = "Size in pixels the shader is rendered at [default: the window size]"
    )]
    size: Option<UVec2>,
    #[cfg(not(target_arch = "wasm32"))]
    #[arg(
        long,
        value_name = "HOST:PORT",
        help = "Also stream the shader picture to this pixelflut server"
    )]
    pixelflut: Option<String>,
    #[cfg(not(target_arch = "wasm32"))]
    #[arg(
        long,
        value_name = "N",
        default_value = "1",
        requires = "pixelflut",
        help = "Number of parallel connections to the pixelflut server"
    )]
    pixelflut_connections: std::num::NonZeroUsize,
    #[cfg(not(target_arch = "wasm32"))]
    #[arg(
        long,
        value_name = "X,Y",
        default_value = "0,0",
        requires = "pixelflut",
        allow_hyphen_values = true,
        value_parser = parse_offset,
        help = "Canvas position of the top-left corner of the picture"
    )]
    pixelflut_offset: UVec2,
}

fn parse_size(text: &str) -> Result<UVec2, String> {
    parse_pair(text, 'x')
        .filter(|size| size.min_element() > 0)
        .ok_or_else(|| "expected two positive whole numbers, like 640x480".into())
}

#[cfg(not(target_arch = "wasm32"))]
fn parse_offset(text: &str) -> Result<UVec2, String> {
    parse_pair(text, ',')
        .ok_or_else(|| "expected two whole numbers that are not negative, like 100,50".into())
}

fn parse_pair(text: &str, separator: char) -> Option<UVec2> {
    let (x, y) = text.split_once(separator)?;
    Some(UVec2::new(x.parse().ok()?, y.parse().ok()?))
}

static FRAGMENT: OnceLock<String> = OnceLock::new();

#[derive(Resource)]
pub struct ShaderPath(PathBuf);

fn main() -> AppExit {
    let opt = Opt::parse();
    let shader_path = PathBuf::from(&opt.shader);

    let config = read_slider_state(&shader_path).unwrap_or_default();

    let fragment_path = if opt.shader.starts_with("assets/") {
        opt.shader.strip_prefix("assets/").unwrap().to_string()
    } else {
        opt.shader
    };
    FRAGMENT.set(fragment_path).unwrap();

    let mut app = App::new();
    app.insert_resource(config)
        .insert_resource(ShaderPath(shader_path.clone()))
        .add_plugins((
            DefaultPlugins,
            Material2dPlugin::<CustomMaterial>::default(),
            UiPlugin,
            ShaderViewerPlugin { size: opt.size },
        ));

    #[cfg(not(target_arch = "wasm32"))]
    if let Some(address) = opt.pixelflut {
        app.add_plugins(pixelflut::PixelflutPlugin {
            address,
            connections: opt.pixelflut_connections,
            offset: opt.pixelflut_offset,
        });
    }

    app.run()
}

const PICTURE_LAYER: RenderLayers = RenderLayers::layer(1);

struct ShaderViewerPlugin {
    size: Option<UVec2>,
}

impl Plugin for ShaderViewerPlugin {
    fn build(&self, app: &mut App) {
        let picture = Picture::new(
            self.size.unwrap_or(UVec2::ONE),
            &mut app.world_mut().resource_mut::<Assets<Image>>(),
        );
        app.insert_resource(picture)
            .add_systems(Startup, setup_cameras)
            .add_systems(Update, update_material);
        if self.size.is_none() {
            app.add_systems(Update, follow_window.before(update_material));
        }
    }
}

#[derive(Resource)]
struct Picture {
    image: Handle<Image>,
    size: UVec2,
}

impl Picture {
    fn new(size: UVec2, images: &mut Assets<Image>) -> Self {
        let format = TextureFormat::Rgba8UnormSrgb;
        Self {
            image: images.add(Image::new_target_texture(size.x, size.y, format, None)),
            size,
        }
    }

    fn whole_in_view(&self) -> Projection {
        Projection::Orthographic(OrthographicProjection {
            scaling_mode: ScalingMode::AutoMin {
                min_width: self.size.x as f32,
                min_height: self.size.y as f32,
            },
            ..OrthographicProjection::default_2d()
        })
    }
}

#[derive(Component)]
struct PictureCamera;

fn setup_cameras(
    mut commands: Commands,
    mut meshes: ResMut<Assets<Mesh>>,
    mut materials: ResMut<Assets<CustomMaterial>>,
    picture: Res<Picture>,
    initial_state: Res<SliderState>,
) {
    commands.spawn((
        PictureCamera,
        Camera2d,
        Camera {
            order: -1,
            ..default()
        },
        RenderTarget::from(picture.image.clone()),
        Projection::Orthographic(OrthographicProjection {
            scaling_mode: ScalingMode::Fixed {
                width: 1.0,
                height: 1.0,
            },
            ..OrthographicProjection::default_2d()
        }),
        PICTURE_LAYER,
    ));
    commands.spawn((
        Mesh2d(meshes.add(Rectangle::new(1.0, 1.0))),
        MeshMaterial2d(materials.add(CustomMaterial {
            time: 0.0,
            resolution: picture.size.as_vec2(),
            sliders_1: initial_state.sliders_1,
            sliders_2: initial_state.sliders_2,
            sliders_3: initial_state.sliders_3,
            sliders_4: initial_state.sliders_4,
            sliders_5: initial_state.sliders_5,
        })),
        PICTURE_LAYER,
    ));
    commands.spawn((Camera2d, IsDefaultUiCamera, picture.whole_in_view()));
    commands.spawn(Sprite {
        image: picture.image.clone(),
        alpha_mode: SpriteAlphaMode::Opaque,
        ..default()
    });
}

fn follow_window(
    window: Single<&Window>,
    mut picture: ResMut<Picture>,
    mut images: ResMut<Assets<Image>>,
    mut target: Single<&mut RenderTarget, With<PictureCamera>>,
    mut projection: Single<&mut Projection, With<IsDefaultUiCamera>>,
    mut sprite: Single<&mut Sprite>,
) {
    let size = window.physical_size();
    if size == picture.size || size.min_element() == 0 {
        return;
    }
    *picture = Picture::new(size, &mut images);
    **target = picture.image.clone().into();
    **projection = picture.whole_in_view();
    sprite.image = picture.image.clone();
}

fn update_material(
    mut materials: ResMut<Assets<CustomMaterial>>,
    handles: Query<&MeshMaterial2d<CustomMaterial>>,
    time: Res<Time>,
    picture: Res<Picture>,
) {
    for handle in handles {
        if let Some(mut m) = materials.get_mut(handle.id()) {
            m.time = time.elapsed_secs();
            m.resolution = picture.size.as_vec2();
        }
    }
}

#[derive(Asset, TypePath, AsBindGroup, Clone)]
struct CustomMaterial {
    #[uniform(0)]
    time: f32,
    #[uniform(1)]
    resolution: Vec2,
    #[uniform(2)]
    sliders_1: Vec4,
    #[uniform(3)]
    sliders_2: Vec4,
    #[uniform(4)]
    sliders_3: Vec4,
    #[uniform(5)]
    sliders_4: Vec4,
    #[uniform(6)]
    sliders_5: Vec4,
}

impl Material2d for CustomMaterial {
    fn vertex_shader() -> bevy::shader::ShaderRef {
        "shaders/default.wgsl".into()
    }

    fn fragment_shader() -> bevy::shader::ShaderRef {
        FRAGMENT.get().unwrap().as_str().into()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse(arguments: &[&str]) -> Result<Opt, clap::Error> {
        Opt::try_parse_from(["runner", "--shader", "a.wesl"].iter().chain(arguments))
    }

    #[test]
    fn size_is_optional_and_offset_starts_at_the_origin() {
        let opt = parse(&[]).unwrap();
        assert_eq!(opt.size, None);
        assert_eq!(opt.pixelflut_offset, UVec2::ZERO);
    }

    #[test]
    fn reads_size_and_offset() {
        let opt = parse(&[
            "--size",
            "640x480",
            "--pixelflut",
            "localhost:1234",
            "--pixelflut-offset",
            "100,50",
        ])
        .unwrap();
        assert_eq!(opt.size, Some(UVec2::new(640, 480)));
        assert_eq!(opt.pixelflut_offset, UVec2::new(100, 50));
    }

    #[test]
    fn rejects_unusable_sizes() {
        for size in ["", "640", "0x480", "640x0", "-1x5", "640x480x2", "axb"] {
            assert!(parse(&["--size", size]).is_err(), "{size:?}");
        }
    }

    #[test]
    fn rejects_unusable_offsets() {
        for offset in ["", "5", "-1,0", "0,-1", "1,2,3", "a,b"] {
            let arguments = ["--pixelflut", "h:1", "--pixelflut-offset", offset];
            assert!(parse(&arguments).is_err(), "{offset:?}");
        }
    }

    #[test]
    fn offset_needs_a_pixelflut_server() {
        assert!(parse(&["--pixelflut-offset", "1,2"]).is_err());
    }
}
