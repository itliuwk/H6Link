//! Portable CarLife command-channel core for the independent H6Link project.
//!
//! Socket, accessory, Bonjour, UI, and media transport integrations live outside
//! this crate. This layer owns framing and the command/session state machine.

use std::fmt;

pub const CHANNEL_PORTS: [u16; 6] = [7240, 8240, 9240, 9241, 9242, 9340];
pub const MAX_COMMAND_PAYLOAD: usize = 4096;

pub mod kind {
    pub const VERSION_REQUEST: u32 = 0x0001_8001;
    pub const VERSION_MATCH: u32 = 0x0001_0002;
    pub const HEAD_UNIT_INFO: u32 = 0x0001_8003;
    pub const MOBILE_INFO: u32 = 0x0001_0004;
    pub const VIDEO_INIT: u32 = 0x0001_8007;
    pub const VIDEO_READY: u32 = 0x0001_0008;
    pub const VIDEO_START: u32 = 0x0001_8009;
    pub const VIDEO_PAUSE: u32 = 0x0001_800a;
    pub const VIDEO_RESET: u32 = 0x0001_800b;
    pub const CHANGE_RATE: u32 = 0x0001_800c;
    pub const RATE_CHANGED: u32 = 0x0001_000d;
    pub const FOREGROUND: u32 = 0x0001_001b;
    pub const TOUCH_ACTION: u32 = 0x0006_8001;
    pub const TOUCH_DOWN: u32 = 0x0006_8002;
    pub const TOUCH_UP: u32 = 0x0006_8003;
    pub const TOUCH_MOVE: u32 = 0x0006_8004;
    pub const TOUCH_CLICK: u32 = 0x0006_8005;
    pub const TOUCH_DOUBLE: u32 = 0x0006_8006;
    pub const TOUCH_LONG: u32 = 0x0006_8007;
    pub const HARD_KEY: u32 = 0x0006_8008;
    pub const TOUCH_BEGIN: u32 = 0x0006_800a;
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Frame {
    pub kind: u32,
    /// Opaque header bytes 2 and 3, preserved without assuming their meaning.
    pub header_metadata: [u8; 2],
    pub payload: Vec<u8>,
}

impl Frame {
    pub fn new(kind: u32, payload: impl Into<Vec<u8>>) -> Self {
        Self {
            kind,
            header_metadata: [0, 0],
            payload: payload.into(),
        }
    }

    pub fn encode(&self) -> Result<Vec<u8>, FrameError> {
        if self.payload.len() > MAX_COMMAND_PAYLOAD || self.payload.len() > u16::MAX as usize {
            return Err(FrameError::PayloadTooLarge(self.payload.len()));
        }
        let mut bytes = Vec::with_capacity(8 + self.payload.len());
        bytes.extend_from_slice(&(self.payload.len() as u16).to_be_bytes());
        bytes.extend_from_slice(&self.header_metadata);
        bytes.extend_from_slice(&self.kind.to_be_bytes());
        bytes.extend_from_slice(&self.payload);
        Ok(bytes)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum FrameError {
    PayloadTooLarge(usize),
}

impl fmt::Display for FrameError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::PayloadTooLarge(size) => {
                write!(f, "CarLife command payload is too large: {size} bytes")
            }
        }
    }
}

impl std::error::Error for FrameError {}

/// Incremental decoder that accepts arbitrary TCP chunk boundaries.
#[derive(Default)]
pub struct FrameDecoder {
    pending: Vec<u8>,
}

impl FrameDecoder {
    pub fn push(&mut self, mut input: &[u8]) -> Result<Vec<Frame>, FrameError> {
        let mut frames = Vec::new();
        loop {
            if self.pending.len() >= 8 {
                let length = u16::from_be_bytes([self.pending[0], self.pending[1]]) as usize;
                if length > MAX_COMMAND_PAYLOAD {
                    self.pending.clear();
                    return Err(FrameError::PayloadTooLarge(length));
                }
                let target = 8 + length;
                if self.pending.len() >= target {
                    let frame_kind =
                        u32::from_be_bytes(self.pending[4..8].try_into().expect("fixed header"));
                    frames.push(Frame {
                        kind: frame_kind,
                        header_metadata: [self.pending[2], self.pending[3]],
                        payload: self.pending[8..target].to_vec(),
                    });
                    self.pending.clear();
                    continue;
                }
            }
            if input.is_empty() {
                break;
            }
            let target = if self.pending.len() < 8 {
                8
            } else {
                8 + u16::from_be_bytes([self.pending[0], self.pending[1]]) as usize
            };
            let needed = target.saturating_sub(self.pending.len());
            let take = needed.min(input.len());
            self.pending.extend_from_slice(&input[..take]);
            input = &input[take..];
        }
        Ok(frames)
    }

    pub fn buffered_bytes(&self) -> usize {
        self.pending.len()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct VideoFormat {
    pub width: u32,
    pub height: u32,
    pub fps: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ControlEvent {
    pub kind: u32,
    pub action: u32,
    pub x: u32,
    pub y: u32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SessionEvent {
    VideoStarted(VideoFormat),
    VideoPaused,
    VideoReset,
    Foreground,
    Control(ControlEvent),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CommandResult {
    pub replies: Vec<Frame>,
    pub events: Vec<SessionEvent>,
}

impl CommandResult {
    fn empty() -> Self {
        Self {
            replies: Vec::new(),
            events: Vec::new(),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum SessionState {
    AwaitingVersion,
    Ready,
    VideoConfigured(VideoFormat),
    Streaming(VideoFormat),
}

pub struct Session {
    state: Option<SessionState>,
    previous_touch: (u32, u32),
}

impl Default for Session {
    fn default() -> Self {
        Self::new()
    }
}

impl Session {
    pub fn new() -> Self {
        Self {
            state: Some(SessionState::AwaitingVersion),
            previous_touch: (0, 0),
        }
    }

    pub fn is_version_accepted(&self) -> bool {
        matches!(
            self.state,
            Some(
                SessionState::Ready | SessionState::VideoConfigured(_) | SessionState::Streaming(_)
            )
        )
    }

    pub fn video_format(&self) -> Option<VideoFormat> {
        match self.state {
            Some(SessionState::VideoConfigured(format) | SessionState::Streaming(format)) => {
                Some(format)
            }
            _ => None,
        }
    }

    pub fn is_streaming(&self) -> bool {
        matches!(self.state, Some(SessionState::Streaming(_)))
    }

    pub fn handle(&mut self, frame: &Frame) -> CommandResult {
        if frame.kind == kind::VERSION_REQUEST {
            self.state = Some(SessionState::AwaitingVersion);
            self.previous_touch = (0, 0);
            if frame.header_metadata == [0, 0]
                && frame.payload.as_slice() == [0x08, 0x01, 0x10, 0x00]
            {
                self.state = Some(SessionState::Ready);
                return CommandResult {
                    replies: vec![Frame::new(kind::VERSION_MATCH, [0x08, 0x01])],
                    events: Vec::new(),
                };
            }
            return CommandResult::empty();
        }
        if !self.is_version_accepted() {
            return CommandResult::empty();
        }

        match frame.kind {
            kind::HEAD_UNIT_INFO => CommandResult {
                replies: vec![Frame::new(kind::MOBILE_INFO, MOBILE_INFO_PAYLOAD)],
                events: Vec::new(),
            },
            kind::VIDEO_INIT => {
                self.state = Some(SessionState::Ready);
                let Some(mut format) = parse_video_format(&frame.payload) else {
                    return CommandResult::empty();
                };
                if format.width != 1280 || format.height != 720 {
                    return CommandResult::empty();
                }
                format.fps = if format.fps == 0 || format.fps >= 30 {
                    30
                } else {
                    format.fps
                };
                self.state = Some(SessionState::VideoConfigured(format));
                CommandResult {
                    replies: vec![Frame::new(kind::VIDEO_READY, encode_video_format(format))],
                    events: Vec::new(),
                }
            }
            kind::VIDEO_START => {
                let Some(format) = self.video_format() else {
                    return CommandResult::empty();
                };
                self.state = Some(SessionState::Streaming(format));
                CommandResult {
                    replies: Vec::new(),
                    events: vec![SessionEvent::VideoStarted(format)],
                }
            }
            kind::VIDEO_PAUSE => {
                if let Some(format) = self.video_format() {
                    self.state = Some(SessionState::VideoConfigured(format));
                }
                CommandResult {
                    replies: Vec::new(),
                    events: vec![SessionEvent::VideoPaused],
                }
            }
            kind::VIDEO_RESET => {
                if self.video_format().is_some() {
                    CommandResult {
                        replies: Vec::new(),
                        events: vec![SessionEvent::VideoReset],
                    }
                } else {
                    CommandResult::empty()
                }
            }
            kind::CHANGE_RATE => {
                let Some(mut format) = self.video_format() else {
                    return CommandResult::empty();
                };
                let Some(fields) = parse_fields(&frame.payload) else {
                    return CommandResult::empty();
                };
                let Some(fps) = fields[0] else {
                    return CommandResult::empty();
                };
                if fps > i32::MAX as u32 || fields[1].is_some() || fields[2].is_some() {
                    return CommandResult::empty();
                }
                format.fps = if fps == 0 || fps >= 30 { 30 } else { fps };
                self.state = Some(if self.is_streaming() {
                    SessionState::Streaming(format)
                } else {
                    SessionState::VideoConfigured(format)
                });
                CommandResult {
                    replies: vec![Frame::new(
                        kind::RATE_CHANGED,
                        encode_varint_field(1, format.fps),
                    )],
                    events: Vec::new(),
                }
            }
            kind::FOREGROUND => CommandResult {
                replies: Vec::new(),
                events: vec![SessionEvent::Foreground],
            },
            kind::TOUCH_ACTION
            | kind::TOUCH_DOWN..=kind::TOUCH_LONG
            | kind::TOUCH_BEGIN
            | kind::HARD_KEY => {
                let Some(event) = self.parse_control(frame) else {
                    return CommandResult::empty();
                };
                CommandResult {
                    replies: Vec::new(),
                    events: vec![SessionEvent::Control(event)],
                }
            }
            _ => CommandResult::empty(),
        }
    }

    fn parse_control(&mut self, frame: &Frame) -> Option<ControlEvent> {
        let fields = parse_fields(&frame.payload)?;
        let event = if frame.kind == kind::TOUCH_ACTION {
            match (fields[0], fields[1], fields[2]) {
                (Some(action @ (1 | 3)), None, None) => ControlEvent {
                    kind: frame.kind,
                    action,
                    x: self.previous_touch.0,
                    y: self.previous_touch.1,
                },
                (Some(action), Some(x), Some(y)) => ControlEvent {
                    kind: frame.kind,
                    action,
                    x,
                    y,
                },
                _ => return None,
            }
        } else if frame.kind == kind::HARD_KEY {
            if fields[1].is_some() || fields[2].is_some() {
                return None;
            }
            ControlEvent {
                kind: frame.kind,
                action: fields[0]?,
                x: 0,
                y: 0,
            }
        } else {
            if fields[2].is_some() {
                return None;
            }
            ControlEvent {
                kind: frame.kind,
                action: frame.kind,
                x: fields[0]?,
                y: fields[1]?,
            }
        };
        if frame.kind != kind::HARD_KEY {
            self.previous_touch = (event.x, event.y);
        }
        Some(event)
    }
}

const MOBILE_INFO_PAYLOAD: &[u8] = &[
    0x0a, 0x03, b'i', b'O', b'S', 0x22, 0x05, b'A', b'p', b'p', b'l', b'e', 0x6a, 0x05, b'A', b'p',
    b'p', b'l', b'e', 0x72, 0x06, b'i', b'P', b'h', b'o', b'n', b'e',
];

fn decode_varint(data: &[u8], cursor: &mut usize) -> Option<u32> {
    let mut value = 0u64;
    for shift in (0..=28).step_by(7) {
        let byte = *data.get(*cursor)?;
        *cursor += 1;
        if shift == 28 && byte > 0x0f {
            return None;
        }
        value |= u64::from(byte & 0x7f) << shift;
        if byte & 0x80 == 0 {
            return u32::try_from(value).ok();
        }
    }
    None
}

fn parse_fields(data: &[u8]) -> Option<[Option<u32>; 3]> {
    let mut fields = [None; 3];
    let mut cursor = 0;
    while cursor < data.len() {
        let tag = decode_varint(data, &mut cursor)?;
        if tag == 0 || tag & 7 != 0 {
            return None;
        }
        let value = decode_varint(data, &mut cursor)?;
        let field = (tag >> 3) as usize;
        if (1..=3).contains(&field) {
            fields[field - 1] = Some(value);
        }
    }
    Some(fields)
}

fn parse_video_format(data: &[u8]) -> Option<VideoFormat> {
    let fields = parse_fields(data)?;
    if fields[2]? > i32::MAX as u32 {
        return None;
    }
    Some(VideoFormat {
        width: fields[0]?,
        height: fields[1]?,
        fps: fields[2]?,
    })
}

fn encode_varint(mut value: u32, output: &mut Vec<u8>) {
    while value >= 0x80 {
        output.push((value as u8) | 0x80);
        value >>= 7;
    }
    output.push(value as u8);
}

fn encode_varint_field(field: u32, value: u32) -> Vec<u8> {
    let mut output = Vec::with_capacity(10);
    encode_varint(field << 3, &mut output);
    encode_varint(value, &mut output);
    output
}

fn encode_video_format(format: VideoFormat) -> Vec<u8> {
    let mut output = Vec::with_capacity(12);
    for (field, value) in [(1, format.width), (2, format.height), (3, format.fps)] {
        encode_varint_field(field, value)
            .iter()
            .for_each(|byte| output.push(*byte));
    }
    output
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn six_channel_map_is_stable() {
        assert_eq!(CHANNEL_PORTS, [7240, 8240, 9240, 9241, 9242, 9340]);
    }

    #[test]
    fn decoder_accepts_fragmented_and_coalesced_frames() {
        let first = Frame::new(kind::VERSION_REQUEST, [0x08, 0x01, 0x10, 0x00])
            .encode()
            .unwrap();
        let second = Frame::new(kind::HEAD_UNIT_INFO, []).encode().unwrap();
        let mut decoder = FrameDecoder::default();
        assert!(decoder.push(&first[..3]).unwrap().is_empty());
        let mut both = first[3..].to_vec();
        both.extend_from_slice(&second);
        let frames = decoder.push(&both).unwrap();
        assert_eq!(
            frames,
            vec![
                Frame::new(kind::VERSION_REQUEST, [8, 1, 16, 0]),
                Frame::new(kind::HEAD_UNIT_INFO, [])
            ]
        );
        assert_eq!(decoder.buffered_bytes(), 0);
    }

    #[test]
    fn decoder_rejects_oversize_payloads() {
        let mut decoder = FrameDecoder::default();
        assert_eq!(
            decoder.push(&[0x10, 0x01, 0, 0, 0, 0, 0, 1]),
            Err(FrameError::PayloadTooLarge(4097))
        );
    }

    #[test]
    fn touch_header_metadata_survives_all_splits_and_session_dispatch() {
        let frames = vec![
            Frame {
                kind: kind::TOUCH_ACTION,
                header_metadata: [0, 1],
                payload: vec![8, 0, 16, 206, 4, 24, 244, 2],
            },
            Frame {
                kind: kind::TOUCH_ACTION,
                header_metadata: [255, 255],
                payload: vec![8, 1],
            },
        ];
        let bytes: Vec<u8> = frames
            .iter()
            .flat_map(|frame| frame.encode().unwrap())
            .collect();
        for split in 0..=bytes.len() {
            let mut decoder = FrameDecoder::default();
            let mut decoded = decoder.push(&bytes[..split]).unwrap();
            decoded.extend(decoder.push(&bytes[split..]).unwrap());
            assert_eq!(decoded, frames);
            assert_eq!(decoder.buffered_bytes(), 0);
            let mut session = Session::new();
            session.handle(&Frame::new(kind::VERSION_REQUEST, [8, 1, 16, 0]));
            for frame in decoded {
                let result = session.handle(&frame);
                assert_eq!(result.events.len(), 1);
                assert!(matches!(
                    result.events[0],
                    SessionEvent::Control(ControlEvent { x: 590, y: 372, .. })
                ));
            }
        }
    }

    #[test]
    fn version_handshake_is_exact_and_resets_session() {
        let mut session = Session::new();
        let accepted = session.handle(&Frame::new(kind::VERSION_REQUEST, [8, 1, 16, 0]));
        assert!(session.is_version_accepted());
        assert_eq!(
            accepted.replies,
            vec![Frame::new(kind::VERSION_MATCH, [8, 1])]
        );
        let mut nonzero = Frame::new(kind::VERSION_REQUEST, [8, 1, 16, 0]);
        nonzero.header_metadata = [0, 1];
        assert!(session.handle(&nonzero).replies.is_empty());
        assert!(!session.is_version_accepted());
        session.handle(&Frame::new(kind::VERSION_REQUEST, [8, 2, 16, 0]));
        assert!(!session.is_version_accepted());
        assert!(session
            .handle(&Frame::new(kind::HEAD_UNIT_INFO, []))
            .replies
            .is_empty());
    }

    #[test]
    fn user_confirmed_h6_header_accepts_press_and_release() {
        // Header and decoded fields are from the 0.2.1 device log.
        // Payload is re-encoded from the fields, not captured packet data.
        let bytes = [
            0, 8, 7, 8, 0, 6, 128, 1, 8, 0, 16, 152, 5, 24, 128, 2, 0, 8, 7, 8, 0, 6, 128, 1, 8, 1,
            16, 152, 5, 24, 128, 2,
        ];
        for split in 0..=bytes.len() {
            let mut decoder = FrameDecoder::default();
            let mut frames = decoder.push(&bytes[..split]).unwrap();
            frames.extend(decoder.push(&bytes[split..]).unwrap());
            assert_eq!(frames.len(), 2);
            assert_eq!(decoder.buffered_bytes(), 0);
            let mut session = Session::new();
            session.handle(&Frame::new(kind::VERSION_REQUEST, [8, 1, 16, 0]));
            for (action, frame) in frames.iter().enumerate() {
                assert_eq!(frame.header_metadata, [7, 8]);
                assert_eq!(
                    session.handle(frame).events,
                    vec![SessionEvent::Control(ControlEvent {
                        kind: kind::TOUCH_ACTION,
                        action: action as u32,
                        x: 664,
                        y: 256,
                    })]
                );
            }
        }
    }

    #[test]
    fn video_init_start_pause_and_rate_change_follow_state() {
        let mut session = Session::new();
        session.handle(&Frame::new(kind::VERSION_REQUEST, [8, 1, 16, 0]));
        let init = session.handle(&Frame::new(
            kind::VIDEO_INIT,
            [8, 0x80, 0x0a, 16, 0xd0, 0x05, 24, 60],
        ));
        assert_eq!(
            session.video_format(),
            Some(VideoFormat {
                width: 1280,
                height: 720,
                fps: 30
            })
        );
        assert_eq!(
            init.replies[0],
            Frame::new(kind::VIDEO_READY, [8, 0x80, 0x0a, 16, 0xd0, 0x05, 24, 30])
        );
        assert_eq!(
            session.handle(&Frame::new(kind::VIDEO_START, [])).events,
            vec![SessionEvent::VideoStarted(VideoFormat {
                width: 1280,
                height: 720,
                fps: 30
            })]
        );
        assert!(session.is_streaming());
        let rate = session.handle(&Frame::new(kind::CHANGE_RATE, [8, 20]));
        assert_eq!(rate.replies, vec![Frame::new(kind::RATE_CHANGED, [8, 20])]);
        assert!(session.is_streaming());
        session.handle(&Frame::new(kind::VIDEO_PAUSE, []));
        assert!(!session.is_streaming());
    }

    #[test]
    fn touch_events_preserve_last_coordinate_for_action_only() {
        let mut session = Session::new();
        session.handle(&Frame::new(kind::VERSION_REQUEST, [8, 1, 16, 0]));
        let point = session.handle(&Frame::new(kind::TOUCH_DOWN, [8, 0x8c, 1, 16, 0xac, 2]));
        assert_eq!(
            point.events,
            vec![SessionEvent::Control(ControlEvent {
                kind: kind::TOUCH_DOWN,
                action: kind::TOUCH_DOWN,
                x: 140,
                y: 300
            })]
        );
        let action = session.handle(&Frame::new(kind::TOUCH_ACTION, [8, 1]));
        assert_eq!(
            action.events,
            vec![SessionEvent::Control(ControlEvent {
                kind: kind::TOUCH_ACTION,
                action: 1,
                x: 140,
                y: 300
            })]
        );
    }

    #[test]
    fn empty_frames_decode_at_every_split_boundary() {
        let bytes = Frame::new(kind::VIDEO_START, []).encode().unwrap();
        for split in 0..=bytes.len() {
            let mut decoder = FrameDecoder::default();
            let mut result = decoder.push(&bytes[..split]).unwrap();
            result.extend(decoder.push(&bytes[split..]).unwrap());
            assert_eq!(result, vec![Frame::new(kind::VIDEO_START, [])]);
            assert_eq!(decoder.buffered_bytes(), 0);
        }
    }

    #[test]
    fn malformed_init_clears_configuration_but_keeps_version() {
        let mut session = Session::default();
        session.handle(&Frame::new(kind::VERSION_REQUEST, [8, 1, 16, 0]));
        session.handle(&Frame::new(kind::VIDEO_PAUSE, []));
        assert!(session.is_version_accepted());
        session.handle(&Frame::new(
            kind::VIDEO_INIT,
            [8, 0x80, 10, 16, 0xd0, 5, 24, 30],
        ));
        session.handle(&Frame::new(kind::VIDEO_START, []));
        session.handle(&Frame::new(kind::VIDEO_RESET, []));
        assert!(session.is_streaming());
        session.handle(&Frame::new(kind::VIDEO_INIT, [8, 1]));
        assert!(session.is_version_accepted());
        assert!(!session.is_streaming());
        assert_eq!(session.video_format(), None);
    }

    #[test]
    fn touch_action_uses_the_recorded_h6_protobuf_shape() {
        let mut session = Session::new();
        session.handle(&Frame::new(kind::VERSION_REQUEST, [8, 1, 16, 0]));
        let result = session.handle(&Frame::new(
            kind::TOUCH_ACTION,
            [8, 0, 16, 206, 4, 24, 244, 2],
        ));
        assert_eq!(
            result.events,
            vec![SessionEvent::Control(ControlEvent {
                kind: kind::TOUCH_ACTION,
                action: 0,
                x: 590,
                y: 372,
            })]
        );
        assert!(session
            .handle(&Frame::new(kind::TOUCH_DOWN, [8, 0x80]))
            .events
            .is_empty());
        assert!(session
            .handle(&Frame::new(kind::HARD_KEY, [8, 1, 16, 2]))
            .events
            .is_empty());
    }
}
