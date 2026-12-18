//! The system voice reports each word as its sound plays. The test speaks
//! out loud, so it runs only when named: `cargo test --test system_words`.
//!
//! AVSpeechSynthesizer answers on the main run loop, as it does in the app,
//! so the sentence speaks on a second thread while `main` runs the loop.

use std::{
    sync::{mpsc, Arc, Mutex},
    thread,
    time::{Duration, Instant},
};

use september_desktop_lib::audio;

#[link(name = "CoreFoundation", kind = "framework")]
extern "C" {
    static kCFRunLoopDefaultMode: *const std::ffi::c_void;
    fn CFRunLoopRunInMode(
        mode: *const std::ffi::c_void,
        seconds: f64,
        return_after_source_handled: u8,
    ) -> i32;
}

fn main() {
    let words = Arc::new(Mutex::new(Vec::new()));
    let heard = Arc::clone(&words);
    let (done, finished) = mpsc::channel();
    thread::spawn(move || {
        let output = audio::default_output().expect("this Mac has a default output");
        let spoken = audio::speak_system("Hello there world", 1.5, &output, |index| {
            heard.lock().unwrap().push(index);
        });
        done.send(spoken).unwrap();
    });

    let began = Instant::now();
    let spoken = loop {
        if let Ok(spoken) = finished.try_recv() {
            break spoken;
        }
        assert!(
            began.elapsed() < Duration::from_secs(20),
            "the system voice did not finish"
        );
        unsafe { CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, 0) };
    };

    spoken.expect("the system voice speaks");
    assert_eq!(*words.lock().unwrap(), [0, 6, 12]);
    println!("system_words: ok");
}
