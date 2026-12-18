//! The sound outputs of this Mac.
//!
//! September speaks with two voices: the voice of the operating system and a
//! cloud voice that plays a file. Both pass through one app-owned audio engine,
//! whose output can change without moving the default output of the Mac.
//!
//! ponytail: raw CoreAudio calls, because this is six properties. A crate for
//! the same job brings a build step and a bindgen dependency.

use std::{
    ffi::{c_void, CStr, CString},
    mem::size_of,
    os::raw::c_char,
    path::Path,
    ptr, thread,
    time::Duration,
};

use serde::Serialize;

type OsStatus = i32;
type AudioObjectId = u32;
type CfStringRef = *const c_void;
/// The native report of one spoken word: the context and the UTF-16 index.
type WordCallback = extern "C" fn(*mut c_void, u64);

/// The object that answers for the whole sound system.
const SYSTEM_OBJECT: AudioObjectId = 1;
const UTF8: u32 = 0x0800_0100;
const MAIN_ELEMENT: u32 = 0;

/// A CoreAudio property carries a four-letter name.
const fn code(name: &[u8; 4]) -> u32 {
    ((name[0] as u32) << 24) | ((name[1] as u32) << 16) | ((name[2] as u32) << 8) | name[3] as u32
}

const DEVICES: u32 = code(b"dev#");
const DEFAULT_OUTPUT: u32 = code(b"dOut");
const TRANSLATE_UID: u32 = code(b"uidd");
const DEVICE_UID: u32 = code(b"uid ");
const OBJECT_NAME: u32 = code(b"lnam");
const STREAMS: u32 = code(b"stm#");
const STREAM_DIRECTION: u32 = code(b"sdir");
const SCOPE_GLOBAL: u32 = code(b"glob");
const SCOPE_INPUT: u32 = code(b"inp ");
const SCOPE_OUTPUT: u32 = code(b"outp");

const NATIVE_ERROR_CAPACITY: usize = 512;

/// The results of `september_speech_file` in `native/audio.m`.
const FILE_INTERRUPTED: i32 = -2;
const FILE_NOT_AUDIO: i32 = -3;
/// The result of `september_speech_stream_begin` for a stopped sentence.
const STREAM_STOPPED: i64 = 0;

#[repr(C)]
struct PropertyAddress {
    selector: u32,
    scope: u32,
    element: u32,
}

impl PropertyAddress {
    const fn global(selector: u32) -> Self {
        Self {
            selector,
            scope: SCOPE_GLOBAL,
            element: MAIN_ELEMENT,
        }
    }

    const fn output(selector: u32) -> Self {
        Self {
            selector,
            scope: SCOPE_OUTPUT,
            element: MAIN_ELEMENT,
        }
    }

    const fn input(selector: u32) -> Self {
        Self {
            selector,
            scope: SCOPE_INPUT,
            element: MAIN_ELEMENT,
        }
    }
}

#[link(name = "CoreAudio", kind = "framework")]
extern "C" {
    fn AudioObjectGetPropertyDataSize(
        object: AudioObjectId,
        address: *const PropertyAddress,
        qualifier_size: u32,
        qualifier: *const c_void,
        size: *mut u32,
    ) -> OsStatus;

    fn AudioObjectGetPropertyData(
        object: AudioObjectId,
        address: *const PropertyAddress,
        qualifier_size: u32,
        qualifier: *const c_void,
        size: *mut u32,
        data: *mut c_void,
    ) -> OsStatus;

    fn september_virtual_microphone_uid() -> *const c_char;
    fn september_virtual_microphone_name() -> *const c_char;
    fn september_virtual_microphone_status() -> bool;
    fn september_virtual_microphone_start(error: *mut c_char, capacity: usize) -> i32;
    fn september_virtual_microphone_stop(error: *mut c_char, capacity: usize) -> i32;
    fn september_audio_output_prepare(
        uid: *const c_char,
        error: *mut c_char,
        capacity: usize,
    ) -> i32;
    fn september_speech_system(
        words: *const c_char,
        speed: f32,
        output_uid: *const c_char,
        on_word: Option<WordCallback>,
        context: *mut c_void,
        error: *mut c_char,
        capacity: usize,
    ) -> i32;
    fn september_speech_file(
        sentence: i64,
        path: *const c_char,
        output_uid: *const c_char,
        error: *mut c_char,
        capacity: usize,
    ) -> i32;
    fn september_speech_stop();
    fn september_speech_claim() -> i64;
    fn september_speech_stream_begin(
        sentence: i64,
        sample_rate: f64,
        output_uid: *const c_char,
        error: *mut c_char,
        capacity: usize,
    ) -> i64;
    fn september_speech_stream_append(
        stream: i64,
        samples: *const i16,
        count: usize,
        error: *mut c_char,
        capacity: usize,
    ) -> i32;
    fn september_speech_stream_finish(stream: i64, error: *mut c_char, capacity: usize) -> i32;
}

#[link(name = "CoreFoundation", kind = "framework")]
extern "C" {
    fn CFStringGetCString(text: CfStringRef, buffer: *mut c_char, size: isize, encoding: u32)
        -> u8;
    fn CFRelease(object: *const c_void);
    fn CFStringCreateWithCString(
        allocator: *const c_void,
        text: *const c_char,
        encoding: u32,
    ) -> CfStringRef;
}

/// One sound output, as a screen shows it.
#[derive(Debug, Clone, Serialize)]
pub struct AudioDevice {
    /// The name that lasts. A device keeps it across a restart and a replug.
    pub uid: String,
    /// The name the user reads, for example `MacBook Pro Speakers`.
    pub name: String,
}

/// The input that calling apps can read.
#[derive(Debug, Clone, Serialize)]
pub struct VirtualMicrophoneStatus {
    pub active: bool,
    pub name: String,
    pub uid: String,
    pub detail: Option<String>,
}

/// What a running microphone tells the user.
///
/// macOS publishes no way to read the answer to its audio-recording question.
/// A refused microphone carries sound with no words in it and reports nothing,
/// so the app names the one setting that mends it.
fn microphone_detail(active: bool) -> Option<String> {
    active.then(|| {
        "If callers hear nothing, allow September under System Settings, \
         Privacy & Security, Audio Recording."
            .to_owned()
    })
}

fn checked(status: OsStatus, what: &str) -> Result<(), String> {
    if status == 0 {
        Ok(())
    } else {
        Err(format!("the sound system could not {what} ({status})"))
    }
}

fn native_result(status: i32, error: &[c_char; NATIVE_ERROR_CAPACITY]) -> Result<(), String> {
    if status == 0 {
        return Ok(());
    }

    let text = unsafe { CStr::from_ptr(error.as_ptr()) }
        .to_string_lossy()
        .into_owned();
    if text.is_empty() {
        Err(format!("the sound system did not answer ({status})"))
    } else {
        Err(text)
    }
}

fn native_text(text: &str, what: &str) -> Result<CString, String> {
    CString::new(text).map_err(|_| format!("{what} contains an unsupported zero byte"))
}

fn property_size(
    object: AudioObjectId,
    address: &PropertyAddress,
    what: &str,
) -> Result<u32, String> {
    let mut size = 0u32;
    let status =
        unsafe { AudioObjectGetPropertyDataSize(object, address, 0, ptr::null(), &mut size) };
    checked(status, what)?;
    Ok(size)
}

fn read_id(
    object: AudioObjectId,
    address: &PropertyAddress,
    what: &str,
) -> Result<AudioObjectId, String> {
    let mut value: AudioObjectId = 0;
    let mut size = size_of::<AudioObjectId>() as u32;
    let status = unsafe {
        AudioObjectGetPropertyData(
            object,
            address,
            0,
            ptr::null(),
            &mut size,
            &mut value as *mut AudioObjectId as *mut c_void,
        )
    };
    checked(status, what)?;
    Ok(value)
}

fn read_ids(
    object: AudioObjectId,
    address: &PropertyAddress,
    what: &str,
) -> Result<Vec<AudioObjectId>, String> {
    let mut size = property_size(object, address, what)?;
    let mut ids = vec![0u32; size as usize / size_of::<AudioObjectId>()];
    if ids.is_empty() {
        return Ok(ids);
    }

    let status = unsafe {
        AudioObjectGetPropertyData(
            object,
            address,
            0,
            ptr::null(),
            &mut size,
            ids.as_mut_ptr() as *mut c_void,
        )
    };
    checked(status, what)?;
    ids.truncate(size as usize / size_of::<AudioObjectId>());
    Ok(ids)
}

fn read_string(
    object: AudioObjectId,
    address: &PropertyAddress,
    what: &str,
) -> Result<String, String> {
    let mut text: CfStringRef = ptr::null();
    let mut size = size_of::<CfStringRef>() as u32;
    let status = unsafe {
        AudioObjectGetPropertyData(
            object,
            address,
            0,
            ptr::null(),
            &mut size,
            &mut text as *mut CfStringRef as *mut c_void,
        )
    };
    checked(status, what)?;
    if text.is_null() {
        return Err(format!(
            "the sound system gave nothing when asked to {what}"
        ));
    }

    // A device name and a UID are both short. The buffer holds either one.
    let mut buffer = [0 as c_char; 256];
    let copied =
        unsafe { CFStringGetCString(text, buffer.as_mut_ptr(), buffer.len() as isize, UTF8) };
    // The property call hands over one reference. This gives it back.
    unsafe { CFRelease(text) };
    if copied == 0 {
        return Err(format!(
            "the sound system gave an unreadable answer to {what}"
        ));
    }

    let bytes: Vec<u8> = buffer
        .iter()
        .take_while(|byte| **byte != 0)
        .map(|byte| *byte as u8)
        .collect();
    String::from_utf8(bytes).map_err(|_| format!("the answer to {what} was not text"))
}

/// Whether the device plays sound. A microphone has no output stream.
fn plays_sound(device: AudioObjectId) -> bool {
    let address = PropertyAddress::output(STREAMS);
    property_size(device, &address, "count the output streams").unwrap_or(0) > 0
}

/// Whether the device records sound. A speaker has no input stream.
fn records_sound(device: AudioObjectId) -> bool {
    let address = PropertyAddress::input(STREAMS);
    if property_size(device, &address, "count the input streams").unwrap_or(0) > 0 {
        return true;
    }

    // A tap-backed aggregate exposes its streams through the global scope.
    // The direction property on each stream marks it as an input.
    read_ids(
        device,
        &PropertyAddress::global(STREAMS),
        "list the device streams",
    )
    .is_ok_and(|streams| {
        streams.into_iter().any(|stream| {
            read_id(
                stream,
                &PropertyAddress::global(STREAM_DIRECTION),
                "read a stream direction",
            ) == Ok(1)
        })
    })
}

fn uid_of(device: AudioObjectId) -> Result<String, String> {
    read_string(
        device,
        &PropertyAddress::global(DEVICE_UID),
        "name a device",
    )
}

/// Every output this Mac can play through, in the order the system gives.
pub fn outputs() -> Result<Vec<AudioDevice>, String> {
    devices(plays_sound)
}

/// Every input this Mac can record from, in the order the system gives.
pub fn inputs() -> Result<Vec<AudioDevice>, String> {
    devices(records_sound)
}

fn devices(keep: fn(AudioObjectId) -> bool) -> Result<Vec<AudioDevice>, String> {
    let address = PropertyAddress::global(DEVICES);
    let mut found = Vec::new();

    for device in read_ids(SYSTEM_OBJECT, &address, "list the sound devices")? {
        if !keep(device) {
            continue;
        }
        // A device that will not answer is left out. One quiet virtual device
        // must not hide the speakers the user can hear.
        let (Ok(uid), Ok(name)) = (
            uid_of(device),
            read_string(
                device,
                &PropertyAddress::global(OBJECT_NAME),
                "read a device name",
            ),
        ) else {
            continue;
        };
        found.push(AudioDevice { uid, name });
    }

    Ok(found)
}

/// The UID of the output the Mac plays through now.
pub fn default_output() -> Result<String, String> {
    let address = PropertyAddress::global(DEFAULT_OUTPUT);
    let device = read_id(SYSTEM_OBJECT, &address, "find the output in use")?;
    uid_of(device)
}

/// Whether this Mac has a sound output with this UID now. The system finds
/// the device by its UID in one call, without a list of every device.
pub fn output_present(uid: &str) -> bool {
    let Ok(native) = native_text(uid, "the sound output identifier") else {
        return false;
    };
    let text = unsafe { CFStringCreateWithCString(ptr::null(), native.as_ptr(), UTF8) };
    if text.is_null() {
        return false;
    }
    let mut device: AudioObjectId = 0;
    let mut size = size_of::<AudioObjectId>() as u32;
    let status = unsafe {
        AudioObjectGetPropertyData(
            SYSTEM_OBJECT,
            &PropertyAddress::global(TRANSLATE_UID),
            size_of::<CfStringRef>() as u32,
            &text as *const CfStringRef as *const c_void,
            &mut size,
            &mut device as *mut AudioObjectId as *mut c_void,
        )
    };
    unsafe { CFRelease(text) };
    status == 0 && device != 0 && plays_sound(device)
}

/// The output September uses, or the system output when no device is saved or
/// the saved device left. The system output is read only when it is needed.
pub fn application_output(
    saved: Option<&str>,
    present: impl FnOnce(&str) -> bool,
    system_default: impl FnOnce() -> Result<String, String>,
) -> Result<String, String> {
    match saved {
        Some(saved) if present(saved) => Ok(saved.to_owned()),
        _ => system_default(),
    }
}

/// Refuses a UID that is not one of this Mac's current sound outputs.
pub fn validate_output(uid: &str) -> Result<(), String> {
    if outputs()?.iter().any(|device| device.uid == uid) {
        Ok(())
    } else {
        Err(format!("this Mac has no output called {uid}"))
    }
}

/// Verifies that a September-owned audio engine can use this output.
pub fn prepare_output(uid: &str) -> Result<(), String> {
    let uid = native_text(uid, "the sound output identifier")?;
    let mut error = [0 as c_char; NATIVE_ERROR_CAPACITY];
    let status = unsafe {
        september_audio_output_prepare(uid.as_ptr(), error.as_mut_ptr(), NATIVE_ERROR_CAPACITY)
    };
    native_result(status, &error)
}

/// Whether the sound system holds a September Microphone device. The check
/// reads no stream, so it is fast when no microphone is there.
pub fn virtual_microphone_published() -> bool {
    unsafe { september_virtual_microphone_status() }
}

/// Whether calling apps can select the September input now.
pub fn virtual_microphone_status() -> VirtualMicrophoneStatus {
    // SAFETY: both functions return pointers to static C strings.
    let (uid, name) = unsafe {
        (
            CStr::from_ptr(september_virtual_microphone_uid()),
            CStr::from_ptr(september_virtual_microphone_name()),
        )
    };
    let uid = uid.to_string_lossy().into_owned();
    let published = virtual_microphone_published();
    let selectable =
        published && inputs().is_ok_and(|devices| devices.iter().any(|device| device.uid == uid));
    VirtualMicrophoneStatus {
        active: selectable,
        name: name.to_string_lossy().into_owned(),
        uid,
        detail: microphone_detail(selectable),
    }
}

/// Publishes the September process tap as one system input.
pub fn virtual_microphone_start() -> Result<VirtualMicrophoneStatus, String> {
    let mut error = [0 as c_char; NATIVE_ERROR_CAPACITY];
    let status =
        unsafe { september_virtual_microphone_start(error.as_mut_ptr(), NATIVE_ERROR_CAPACITY) };
    native_result(status, &error)?;
    wait_for_microphone(true)
}

/// Removes the system input and its process tap.
pub fn virtual_microphone_stop() -> Result<VirtualMicrophoneStatus, String> {
    let mut error = [0 as c_char; NATIVE_ERROR_CAPACITY];
    let status =
        unsafe { september_virtual_microphone_stop(error.as_mut_ptr(), NATIVE_ERROR_CAPACITY) };
    native_result(status, &error)?;
    wait_for_microphone(false)
}

fn wait_for_microphone(active: bool) -> Result<VirtualMicrophoneStatus, String> {
    for _ in 0..100 {
        let status = virtual_microphone_status();
        if status.active == active {
            return Ok(status);
        }
        thread::sleep(Duration::from_millis(10));
    }

    let action = if active { "appear" } else { "disappear" };
    Err(format!(
        "September Microphone did not {action} in the sound system"
    ))
}

/// Speaks with the operating-system voice from the native process.
///
/// `on_word` gets the UTF-16 index of each word in `text` when its sound
/// begins to play. The index counts as a JavaScript string does. Every call
/// comes before this function returns.
pub fn speak_system<F: FnMut(usize) + Send>(
    text: &str,
    speed: f32,
    output_uid: &str,
    mut on_word: F,
) -> Result<(), String> {
    extern "C" fn word<F: FnMut(usize)>(context: *mut c_void, location: u64) {
        // SAFETY: `context` is the `on_word` of the call below, which lives
        // until the native function returns. One serial queue makes every
        // call, so no two calls overlap.
        let on_word = unsafe { &mut *(context as *mut F) };
        on_word(location as usize);
    }

    let words = native_text(text, "the words")?;
    let output = native_text(output_uid, "the sound output identifier")?;
    let mut error = [0 as c_char; NATIVE_ERROR_CAPACITY];
    let status = unsafe {
        september_speech_system(
            words.as_ptr(),
            speed,
            output.as_ptr(),
            Some(word::<F>),
            &mut on_word as *mut F as *mut c_void,
            error.as_mut_ptr(),
            NATIVE_ERROR_CAPACITY,
        )
    };
    native_result(status, &error)
}

/// How a voice file ended.
#[derive(Debug, PartialEq, Eq)]
pub enum Played {
    /// The whole file played, or a stop ended it.
    Whole,
    /// The sound began, then the output changed under it.
    Interrupted(String),
}

/// Plays one cloud-voice file from the native process.
///
/// A file of `sentence` plays only while no stop or newer sentence came after
/// it. A file that is not audio is removed, so the next request asks the
/// service again.
pub fn play_speech_file(sentence: i64, path: &Path, output_uid: &str) -> Result<Played, String> {
    let native_path = native_text(&path.to_string_lossy(), "the voice file path")?;
    let output = native_text(output_uid, "the sound output identifier")?;
    let mut error = [0 as c_char; NATIVE_ERROR_CAPACITY];
    let status = unsafe {
        september_speech_file(
            sentence,
            native_path.as_ptr(),
            output.as_ptr(),
            error.as_mut_ptr(),
            NATIVE_ERROR_CAPACITY,
        )
    };
    match status {
        FILE_INTERRUPTED => Ok(Played::Interrupted(
            native_result(status, &error).unwrap_err(),
        )),
        FILE_NOT_AUDIO => {
            if let Err(removal) = std::fs::remove_file(path) {
                eprintln!("[audio] could not remove a voice file that is not audio: {removal}");
            }
            native_result(status, &error).map(|()| Played::Whole)
        }
        _ => native_result(status, &error).map(|()| Played::Whole),
    }
}

/// Stops every native voice now, and every sentence that has not begun to play.
pub fn stop_speech() {
    unsafe { september_speech_stop() };
}

/// Stops every native voice now, and gives the number of the next sentence.
pub fn claim_speech() -> i64 {
    unsafe { september_speech_claim() }
}

/// A cloud-voice sentence that plays while its samples arrive.
///
/// It plays through the same native engine as the other voices, so the process
/// tap hears it. A stop ends it like any other voice.
pub struct SpeechStream(i64);

impl SpeechStream {
    /// Opens the stream on the September output, for 16-bit mono samples,
    /// while no stop or newer sentence came after `sentence`.
    pub fn begin(sentence: i64, sample_rate: u32, output_uid: &str) -> Result<Self, String> {
        let output = native_text(output_uid, "the sound output identifier")?;
        let mut error = [0 as c_char; NATIVE_ERROR_CAPACITY];
        let stream = unsafe {
            september_speech_stream_begin(
                sentence,
                f64::from(sample_rate),
                output.as_ptr(),
                error.as_mut_ptr(),
                NATIVE_ERROR_CAPACITY,
            )
        };
        if stream == STREAM_STOPPED {
            return Err("the voice stopped".into());
        }
        if stream < 0 {
            native_result(-1, &error)?;
        }
        Ok(Self(stream))
    }

    /// Plays these samples directly after the samples before them.
    pub fn append(&self, samples: &[i16]) -> Result<(), String> {
        let mut error = [0 as c_char; NATIVE_ERROR_CAPACITY];
        let status = unsafe {
            september_speech_stream_append(
                self.0,
                samples.as_ptr(),
                samples.len(),
                error.as_mut_ptr(),
                NATIVE_ERROR_CAPACITY,
            )
        };
        native_result(status, &error)
    }

    /// Waits until the last samples play, or until a stop.
    pub fn finish(self) -> Result<(), String> {
        let mut error = [0 as c_char; NATIVE_ERROR_CAPACITY];
        let status = unsafe {
            september_speech_stream_finish(self.0, error.as_mut_ptr(), NATIVE_ERROR_CAPACITY)
        };
        native_result(status, &error)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_output_has_a_name_and_a_lasting_identifier() {
        let devices = outputs().expect("this Mac lists its outputs");
        assert!(!devices.is_empty(), "a Mac always has one output");

        for device in &devices {
            assert!(
                !device.uid.is_empty(),
                "an output without a UID cannot be chosen again"
            );
            assert!(!device.name.is_empty(), "a user picks an output by name");
        }
    }

    #[test]
    fn the_output_in_use_is_one_of_the_outputs() {
        let chosen = default_output().expect("this Mac has a default output");
        let devices = outputs().unwrap();
        assert!(devices.iter().any(|device| device.uid == chosen));
    }

    #[test]
    fn september_uses_its_saved_output_without_asking_for_the_system_default() {
        let output = application_output(
            Some("headphones"),
            |uid| uid == "headphones",
            || panic!("a present saved output needs no system default"),
        );

        assert_eq!(output.unwrap(), "headphones");
    }

    #[test]
    fn september_follows_the_system_when_its_saved_output_is_gone() {
        let output = application_output(
            Some("unplugged"),
            |uid| uid == "mac-speakers",
            || Ok("mac-speakers".into()),
        );

        assert_eq!(output.unwrap(), "mac-speakers");
    }

    #[test]
    fn september_follows_the_system_without_a_saved_output() {
        let output = application_output(
            None,
            |_| panic!("no saved output needs no lookup"),
            || Ok("mac-speakers".into()),
        );

        assert_eq!(output.unwrap(), "mac-speakers");
    }

    #[test]
    fn the_output_in_use_is_found_by_its_identifier() {
        assert!(output_present(&default_output().unwrap()));
        assert!(!output_present("no-such-device"));
    }

    #[test]
    fn preparing_septembers_output_does_not_move_the_system_output() {
        let before = default_output().unwrap();
        let chosen = outputs()
            .unwrap()
            .into_iter()
            .find(|device| device.uid != before)
            .map(|device| device.uid)
            .unwrap_or_else(|| before.clone());

        prepare_output(&chosen).expect("September can route to a listed output");

        assert_eq!(default_output().unwrap(), before);
    }

    #[test]
    fn a_running_microphone_says_where_a_silent_call_is_mended() {
        let detail = microphone_detail(true).expect("a running microphone explains itself");

        assert!(detail.contains("Audio Recording"), "{detail}");
    }

    #[test]
    fn a_stopped_microphone_says_nothing() {
        assert_eq!(microphone_detail(false), None);
    }

    #[test]
    fn an_output_that_is_gone_is_refused() {
        assert!(validate_output("no-such-device").is_err());
    }
}
