//! Mirrors the primary window onto a pixelflut server.
//!
//! Add [`PixelflutPlugin`] to stream whatever the window shows. Sending runs on its own threads, so
//! a slow or unreachable server never holds up rendering.

use std::{
    io::{self, BufRead, BufReader, Read, Write},
    net::TcpStream,
    num::NonZeroUsize,
    sync::{Arc, Condvar, Mutex},
    thread,
    time::Duration,
};

use bevy::{
    prelude::*,
    render::{
        render_resource::TextureFormat,
        view::screenshot::{Screenshot, ScreenshotCaptured},
    },
};

const IO_TIMEOUT: Duration = Duration::from_secs(5);
const RECONNECT_DELAY: Duration = Duration::from_secs(1);
const PIXELS_PER_BATCH: usize = 4096;
const ROW_INTERLEAVE: u32 = 8;
const HEX: [[u8; 2]; 256] = hex_table();

/// Streams the primary window to a pixelflut server for as long as the app runs.
///
/// The image is placed at the canvas origin and shrunk, keeping its aspect ratio, when it is larger
/// than the canvas. A lost or refused connection is logged and retried.
pub struct PixelflutPlugin {
    /// `host:port` of the server.
    pub address: String,
    /// Number of parallel connections the pixels are divided between.
    pub connections: NonZeroUsize,
}

impl Plugin for PixelflutPlugin {
    fn build(&self, app: &mut App) {
        let latest = LatestFrame::default();
        let count = self.connections.get();
        for index in 0..count {
            let address = self.address.clone();
            let latest = latest.clone();
            let share = Share { index, count };
            thread::Builder::new()
                .name(format!("pixelflut-{index}"))
                .spawn(move || stream_forever(&address, &latest, share))
                .expect("failed to spawn a pixelflut thread");
        }
        app.insert_resource(latest)
            .add_systems(Update, request_capture)
            .add_observer(publish_capture);
    }
}

fn request_capture(mut commands: Commands) {
    commands.spawn(Screenshot::primary_window());
}

fn publish_capture(mut captured: On<ScreenshotCaptured>, latest: Res<LatestFrame>) {
    let image = &mut captured.event_mut().image;
    let format = image.texture_descriptor.format;
    let rgb_offsets = match format {
        TextureFormat::Rgba8Unorm | TextureFormat::Rgba8UnormSrgb => [0, 1, 2],
        TextureFormat::Bgra8Unorm | TextureFormat::Bgra8UnormSrgb => [2, 1, 0],
        _ => {
            warn_once!("pixelflut: cannot send window format {format:?}");
            return;
        }
    };
    let size = image.size();
    if let Some(data) = image.data.take() {
        latest.publish(Frame {
            size,
            rgb_offsets,
            data,
        });
    }
}

struct Frame {
    size: UVec2,
    rgb_offsets: [usize; 3],
    data: Vec<u8>,
}

#[derive(Resource, Clone, Default)]
struct LatestFrame(Arc<(Mutex<Option<Arc<Frame>>>, Condvar)>);

impl LatestFrame {
    fn publish(&self, frame: Frame) {
        let (slot, published) = &*self.0;
        let previous = slot.lock().unwrap().replace(Arc::new(frame));
        published.notify_all();
        drop(previous);
    }

    fn wait(&self) -> Arc<Frame> {
        let (slot, published) = &*self.0;
        let guard = published
            .wait_while(slot.lock().unwrap(), |frame| frame.is_none())
            .unwrap();
        guard.clone().unwrap()
    }
}

#[derive(Clone, Copy)]
struct Share {
    index: usize,
    count: usize,
}

fn stream_forever(address: &str, latest: &LatestFrame, share: Share) {
    loop {
        if let Err(error) = stream(address, latest, share) {
            warn!("pixelflut: {address}: {error}, reconnecting");
        }
        thread::sleep(RECONNECT_DELAY);
    }
}

fn stream(address: &str, latest: &LatestFrame, share: Share) -> io::Result<()> {
    let mut connection = TcpStream::connect(address)?;
    connection.set_read_timeout(Some(IO_TIMEOUT))?;
    connection.set_write_timeout(Some(IO_TIMEOUT))?;
    let canvas = query_canvas_size(&mut connection)?;
    loop {
        let size = latest.wait().size;
        let mut commands = PixelCommands::new(size, canvas, share);
        if commands.is_empty() {
            thread::sleep(RECONNECT_DELAY);
            continue;
        }
        while commands.send_pass(latest, &mut connection)? {}
    }
}

fn query_canvas_size(connection: &mut TcpStream) -> io::Result<UVec2> {
    connection.write_all(b"SIZE\n")?;
    let mut reply = String::new();
    BufReader::new(connection.take(64)).read_line(&mut reply)?;
    parse_canvas_size(&reply).ok_or_else(|| {
        io::Error::new(
            io::ErrorKind::InvalidData,
            format!("unexpected reply to SIZE: {reply:?}"),
        )
    })
}

fn parse_canvas_size(reply: &str) -> Option<UVec2> {
    let mut words = reply.split_whitespace();
    if words.next()? != "SIZE" {
        return None;
    }
    let size = UVec2::new(words.next()?.parse().ok()?, words.next()?.parse().ok()?);
    (size.min_element() > 0).then_some(size)
}

fn fit(size: UVec2, canvas: UVec2) -> UVec2 {
    let scale = (canvas.as_dvec2() / size.as_dvec2()).min_element().min(1.0);
    (size.as_dvec2() * scale)
        .round()
        .as_uvec2()
        .clamp(UVec2::ONE, canvas)
}

struct PixelSlot {
    source: usize,
    color: usize,
}

struct PixelCommands {
    frame_size: UVec2,
    text: Vec<u8>,
    slots: Vec<PixelSlot>,
}

impl PixelCommands {
    fn new(frame_size: UVec2, canvas: UVec2, share: Share) -> Self {
        let mut text = Vec::new();
        let mut slots = Vec::new();
        if frame_size.min_element() > 0 {
            let target = fit(frame_size, canvas);
            let rows = (0..ROW_INTERLEAVE)
                .flat_map(|first| (first..target.y).step_by(ROW_INTERLEAVE as usize))
                .skip(share.index)
                .step_by(share.count);
            for y in rows {
                let source_y = scale_index(y, target.y, frame_size.y);
                for x in 0..target.x {
                    let source_x = scale_index(x, target.x, frame_size.x);
                    write!(text, "PX {x} {y} ").expect("writing to a Vec cannot fail");
                    slots.push(PixelSlot {
                        source: (source_y * frame_size.x as usize + source_x) * 4,
                        color: text.len(),
                    });
                    text.extend_from_slice(b"000000\n");
                }
            }
        }
        Self {
            frame_size,
            text,
            slots,
        }
    }

    fn is_empty(&self) -> bool {
        self.slots.is_empty()
    }

    fn send_pass(&mut self, latest: &LatestFrame, out: &mut impl Write) -> io::Result<bool> {
        let mut start = 0;
        for batch in self.slots.chunks(PIXELS_PER_BATCH) {
            let frame = latest.wait();
            if frame.size != self.frame_size {
                return Ok(false);
            }
            let [r, g, b] = frame.rgb_offsets;
            for slot in batch {
                let pixel = &frame.data[slot.source..slot.source + 4];
                let color = &mut self.text[slot.color..slot.color + 6];
                color[0..2].copy_from_slice(&HEX[pixel[r] as usize]);
                color[2..4].copy_from_slice(&HEX[pixel[g] as usize]);
                color[4..6].copy_from_slice(&HEX[pixel[b] as usize]);
            }
            let end = batch.last().map_or(start, |slot| slot.color + 7);
            out.write_all(&self.text[start..end])?;
            start = end;
        }
        Ok(true)
    }
}

fn scale_index(index: u32, target: u32, source: u32) -> usize {
    (index as u64 * source as u64 / target as u64) as usize
}

const fn hex_table() -> [[u8; 2]; 256] {
    let digits = b"0123456789abcdef";
    let mut table = [[0; 2]; 256];
    let mut value = 0;
    while value < 256 {
        table[value] = [digits[value >> 4], digits[value & 15]];
        value += 1;
    }
    table
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{collections::BTreeSet, net::TcpListener};

    const WHOLE: Share = Share { index: 0, count: 1 };

    fn frame(size: UVec2, rgb_offsets: [usize; 3], pixel: [u8; 4]) -> Frame {
        Frame {
            size,
            rgb_offsets,
            data: pixel.repeat((size.x * size.y) as usize),
        }
    }

    fn pass(commands: &mut PixelCommands, latest: &LatestFrame) -> String {
        let mut out = Vec::new();
        assert!(commands.send_pass(latest, &mut out).unwrap());
        String::from_utf8(out).unwrap()
    }

    #[test]
    fn sends_one_command_per_pixel_in_rgb_order() {
        let size = UVec2::new(2, 1);
        let latest = LatestFrame::default();
        latest.publish(frame(size, [2, 1, 0], [0x01, 0x02, 0xab, 0xff]));
        let mut commands = PixelCommands::new(size, UVec2::splat(100), WHOLE);
        assert_eq!(
            pass(&mut commands, &latest),
            "PX 0 0 ab0201\nPX 1 0 ab0201\n"
        );
    }

    #[test]
    fn next_pass_sends_the_newest_frame() {
        let size = UVec2::ONE;
        let latest = LatestFrame::default();
        let mut commands = PixelCommands::new(size, UVec2::splat(100), WHOLE);
        latest.publish(frame(size, [0, 1, 2], [1, 1, 1, 255]));
        assert_eq!(pass(&mut commands, &latest), "PX 0 0 010101\n");
        latest.publish(frame(size, [0, 1, 2], [2, 2, 2, 255]));
        assert_eq!(pass(&mut commands, &latest), "PX 0 0 020202\n");
    }

    #[test]
    fn resized_frame_ends_the_pass() {
        let latest = LatestFrame::default();
        latest.publish(frame(UVec2::splat(3), [0, 1, 2], [0; 4]));
        let mut commands = PixelCommands::new(UVec2::splat(2), UVec2::splat(100), WHOLE);
        assert!(!commands.send_pass(&latest, &mut Vec::new()).unwrap());
    }

    #[test]
    fn shares_cover_every_pixel_exactly_once() {
        let size = UVec2::new(120, 101);
        let latest = LatestFrame::default();
        latest.publish(frame(size, [0, 1, 2], [0; 4]));
        let sent: Vec<String> = (0..3)
            .flat_map(|index| {
                let share = Share { index, count: 3 };
                let mut commands = PixelCommands::new(size, size, share);
                pass(&mut commands, &latest)
                    .lines()
                    .map(String::from)
                    .collect::<Vec<_>>()
            })
            .collect();
        assert_eq!(sent.len(), 120 * 101);
        assert_eq!(sent.iter().collect::<BTreeSet<_>>().len(), sent.len());
    }

    #[test]
    fn large_frames_shrink_to_the_canvas_and_small_ones_keep_their_size() {
        let canvas = UVec2::new(1280, 720);
        assert_eq!(fit(UVec2::new(2560, 1080), canvas), UVec2::new(1280, 540));
        assert_eq!(fit(UVec2::new(640, 480), canvas), UVec2::new(640, 480));
        assert_eq!(fit(UVec2::new(100_000, 1), canvas), UVec2::new(1280, 1));
    }

    #[test]
    fn rejects_malformed_size_replies() {
        assert_eq!(
            parse_canvas_size("SIZE 1920 1080\n"),
            Some(UVec2::new(1920, 1080))
        );
        for reply in ["", "SIZE", "SIZE 0 10", "ERROR 1 2", "SIZE a b"] {
            assert_eq!(parse_canvas_size(reply), None, "{reply:?}");
        }
    }

    #[test]
    fn streams_pixels_after_asking_for_the_canvas_size() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = listener.local_addr().unwrap().to_string();
        let latest = LatestFrame::default();
        latest.publish(frame(UVec2::ONE, [0, 1, 2], [0xff, 0, 0, 0xff]));
        let client = thread::spawn(move || stream(&address, &latest, WHOLE));

        let (server, _) = listener.accept().unwrap();
        let mut lines = BufReader::new(&server).lines();
        assert_eq!(lines.next().unwrap().unwrap(), "SIZE");
        (&server).write_all(b"SIZE 10 10\n").unwrap();
        assert_eq!(lines.next().unwrap().unwrap(), "PX 0 0 ff0000");
        assert_eq!(lines.next().unwrap().unwrap(), "PX 0 0 ff0000");
        drop(lines);
        drop(server);
        assert!(client.join().unwrap().is_err());
    }
}
