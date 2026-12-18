//! The one app window, the floating `panel`.

use std::sync::{
    atomic::{AtomicBool, Ordering},
    Mutex,
};

use serde::Serialize;
use serde_json::Value;
use tauri::{
    image::Image,
    menu::{Menu, MenuItem},
    tray::TrayIconBuilder,
    AppHandle, Manager, PhysicalPosition, PhysicalSize, RunEvent, Runtime, State, WebviewWindow,
    WebviewWindowBuilder, WindowEvent,
};
use tauri_plugin_global_shortcut::{Code, GlobalShortcutExt, Modifiers, Shortcut, ShortcutState};

use crate::rpc::BackendState;

/// The label of the panel in `tauri.conf.json`.
const PANEL: &str = "panel";

/// The setting that keeps the panel above other apps. It is on until the user
/// turns it off.
const PANEL_FLOAT_SETTING: &str = "panel-float";

/// The global key that shows and hides the panel, as macOS writes it.
const SHORTCUT_KEYS: &str = "⌃⌥Space";

/// The size and place of the panel before Present filled the screen.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct Bounds {
    size: PhysicalSize<u32>,
    position: PhysicalPosition<i32>,
}

/// The bounds of the panel while Present fills the screen. The window state
/// plugin saves the size of the panel when the app quits, so a quit during
/// Present first gives the panel back these bounds.
#[derive(Default)]
pub(crate) struct Presentation(Mutex<Option<Bounds>>);

impl Presentation {
    /// Keeps `bounds` when no presentation runs. The answer says whether a
    /// presentation began.
    fn begin(&self, bounds: Bounds) -> bool {
        let Ok(mut kept) = self.0.lock() else {
            return false;
        };
        if kept.is_some() {
            return false;
        }
        *kept = Some(bounds);
        true
    }

    /// Ends the presentation, and gives the bounds from before it.
    fn end(&self) -> Option<Bounds> {
        self.0.lock().ok()?.take()
    }
}

/// Whether September holds the global key. Another app can own it.
#[derive(Default)]
pub(crate) struct ShortcutStatus(AtomicBool);

/// The global key, as the settings screen shows it.
#[derive(Debug, Serialize)]
pub(crate) struct PanelShortcut {
    pub(crate) registered: bool,
    pub(crate) keys: String,
}

impl ShortcutStatus {
    fn set(&self, registered: bool) {
        self.0.store(registered, Ordering::Relaxed);
    }

    fn get(&self) -> PanelShortcut {
        PanelShortcut {
            registered: self.0.load(Ordering::Relaxed),
            keys: SHORTCUT_KEYS.to_owned(),
        }
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum Toggle {
    Show,
    Hide,
}

/// The global key hides the panel when the panel is visible and is the key
/// window. In all other states, the key shows the panel.
pub fn panel_toggle(visible: bool, key: bool) -> Toggle {
    if visible && key {
        Toggle::Hide
    } else {
        Toggle::Show
    }
}

/// The macOS activation policy of September.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Policy {
    /// A Dock icon and a place in Command-Tab.
    Regular,
    /// No Dock icon and no place in Command-Tab.
    Accessory,
}

/// During setup, and with the float off, September is a normal app. With the
/// float on, September is a floating panel with no Dock icon.
pub fn policy(setup: bool, float: bool) -> Policy {
    if float && !setup {
        Policy::Accessory
    } else {
        Policy::Regular
    }
}

fn panel<R: Runtime>(app: &AppHandle<R>) -> tauri::Result<WebviewWindow<R>> {
    app.get_webview_window(PANEL)
        .ok_or(tauri::Error::WindowNotFound)
}

/// Shows and focuses the panel.
pub fn show_panel<R: Runtime>(app: &AppHandle<R>) -> tauri::Result<()> {
    let panel = panel(app)?;
    panel.show()?;
    #[cfg(target_os = "macos")]
    {
        let ns_window = panel.ns_window()? as usize;
        panel.run_on_main_thread(move || {
            // SAFETY: the closure runs on the main thread, and the pointer is
            // the NSWindow of the panel, which lives as long as the app.
            unsafe {
                september_window_buttons(ns_window as *mut std::ffi::c_void, BUTTONS.0, BUTTONS.1)
            };
        })?;
    }
    panel.set_focus()
}

/// Hides the panel instead of closing it, so the app keeps running.
pub(crate) fn on_window_event<R: Runtime>(window: &tauri::Window<R>, event: &WindowEvent) {
    if let WindowEvent::CloseRequested { api, .. } = event {
        if window.label() == PANEL {
            api.prevent_close();
            if let Err(error) = window.hide() {
                eprintln!("[window] could not hide the panel: {error}");
            }
        }
    }
}

/// A click on the Dock icon shows the panel. A quit during Present gives the
/// panel back its size before the window state plugin saves it.
pub(crate) fn on_run_event<R: Runtime>(app: &AppHandle<R>, event: &RunEvent) {
    if let RunEvent::ExitRequested { .. } = event {
        if let Some(presentation) = app.try_state::<Presentation>() {
            if let Err(error) = panel(app).and_then(|panel| end_presentation(&panel, &presentation))
            {
                eprintln!("[window] could not end the presentation: {error}");
            }
        }
    }
    #[cfg(target_os = "macos")]
    if let RunEvent::Reopen { .. } = event {
        if let Err(error) = show_panel(app) {
            eprintln!("[window] could not show the panel: {error}");
        }
    }
}

/// Shows the panel, or hides it when it is the key window.
pub fn toggle_panel<R: Runtime>(app: &AppHandle<R>) -> tauri::Result<()> {
    let window = panel(app)?;
    match panel_toggle(window.is_visible()?, window.is_focused()?) {
        Toggle::Hide => window.hide(),
        Toggle::Show => show_panel(app),
    }
}

#[cfg(target_os = "macos")]
extern "C" {
    fn september_window_float(ns_window: *mut std::ffi::c_void, on: bool);
    fn september_window_buttons(ns_window: *mut std::ffi::c_void, x: f64, y: f64);
}

/// The saved float choice. Only a saved `false` turns the float off.
pub fn float_on(saved: Option<&Value>) -> bool {
    saved.and_then(Value::as_bool).unwrap_or(true)
}

fn saved_float(state: &BackendState) -> Result<bool, String> {
    Ok(float_on(state.setting(PANEL_FLOAT_SETTING)?.as_ref()))
}

/// Keeps the panel above other apps, an app in full screen, and each Space, or
/// makes it a normal window. Sets the activation policy to match.
fn apply_float<R: Runtime>(app: &AppHandle<R>, setup: bool, float: bool) -> tauri::Result<()> {
    let policy = policy(setup, float);
    let on = policy == Policy::Accessory;
    #[cfg(target_os = "macos")]
    app.set_activation_policy(match policy {
        Policy::Regular => tauri::ActivationPolicy::Regular,
        Policy::Accessory => tauri::ActivationPolicy::Accessory,
    })?;
    let panel = panel(app)?;
    panel.set_always_on_top(on)?;
    panel.set_visible_on_all_workspaces(on)?;
    #[cfg(target_os = "macos")]
    {
        let ns_window = panel.ns_window()? as usize;
        panel.run_on_main_thread(move || {
            // SAFETY: the closure runs on the main thread, and the pointer is
            // the NSWindow of the panel, which lives as long as the app.
            unsafe { september_window_float(ns_window as *mut std::ffi::c_void, on) };
        })?;
    }
    Ok(())
}

/// The place of the window buttons over the header, in points: the left inset,
/// and the height that the title bar gains.
#[cfg(target_os = "macos")]
const BUTTONS: (f64, f64) = (20.0, 32.0);

/// Accepts each download of the panel. When WebKit asks the navigation
/// delegate about a download, wry cancels it unless a handler exists. Wry saves the file in the Downloads folder under the suggested
/// name and adds " (1)" when a file of that name exists. The log leaves out
/// the name, because a file name can hold the words of the user.
fn on_download<R: Runtime>(_: tauri::Webview<R>, event: tauri::webview::DownloadEvent<'_>) -> bool {
    if let tauri::webview::DownloadEvent::Finished { success, .. } = event {
        if success {
            eprintln!("[window] saved a download to the Downloads folder");
        } else {
            eprintln!("[window] a download failed");
        }
    }
    true
}

/// Makes the panel from its entry in `tauri.conf.json`. The title bar is an
/// overlay, and the window buttons sit at the middle of the 64-point indigo
/// header. Only the builder passes this position to the webview, so the
/// config does not create the panel.
pub fn create_panel(app: &tauri::App) -> tauri::Result<()> {
    let config = app
        .config()
        .app
        .windows
        .iter()
        .find(|window| window.label == PANEL)
        .ok_or(tauri::Error::WindowNotFound)?;
    let builder = WebviewWindowBuilder::from_config(app.handle(), config)?.on_download(on_download);
    #[cfg(target_os = "macos")]
    let builder = builder.traffic_light_position(tauri::LogicalPosition::new(BUTTONS.0, BUTTONS.1));
    builder.build()?;
    Ok(())
}

/// Makes the panel, applies the saved float choice, and adds the menu bar item
/// and the global key.
pub(crate) fn setup(app: &mut tauri::App) -> Result<(), Box<dyn std::error::Error>> {
    create_panel(app)?;
    let float = saved_float(&app.state::<BackendState>())?;
    apply_float(app.handle(), false, float)?;

    let menu = Menu::with_items(
        app,
        &[
            &MenuItem::with_id(app, "show-panel", "Show Panel", true, None::<&str>)?,
            &MenuItem::with_id(app, "quit", "Quit September", true, None::<&str>)?,
        ],
    )?;
    TrayIconBuilder::with_id("september")
        .icon(Image::from_bytes(include_bytes!("../icons/tray.png"))?)
        .icon_as_template(true)
        .tooltip("September")
        .menu(&menu)
        .on_menu_event(|app, event| match event.id().as_ref() {
            "show-panel" => {
                if let Err(error) = show_panel(app) {
                    eprintln!("[window] could not show the panel: {error}");
                }
            }
            "quit" => app.exit(0),
            _ => {}
        })
        .build(app)?;

    app.handle().plugin(
        tauri_plugin_global_shortcut::Builder::new()
            .with_handler(|app, _, event| {
                if event.state == ShortcutState::Pressed {
                    if let Err(error) = toggle_panel(app) {
                        eprintln!("[window] could not toggle the panel: {error}");
                    }
                }
            })
            .build(),
    )?;
    // Another app can own the key. The menu bar item still shows the panel,
    // and the settings screen says that the key is taken.
    app.manage(Presentation::default());
    let shortcut = ShortcutStatus::default();
    match app.global_shortcut().register(Shortcut::new(
        Some(Modifiers::CONTROL | Modifiers::ALT),
        Code::Space,
    )) {
        Ok(()) => shortcut.set(true),
        Err(error) => eprintln!("[window] the global key is not available: {error}"),
    }
    app.manage(shortcut);
    Ok(())
}

#[tauri::command]
pub(crate) fn panel_show(app: AppHandle) -> Result<(), String> {
    show_panel(&app).map_err(|error| error.to_string())
}

#[tauri::command]
pub(crate) fn panel_hide(app: AppHandle) -> Result<(), String> {
    panel(&app)
        .and_then(|panel| panel.hide())
        .map_err(|error| error.to_string())
}

#[tauri::command(async)]
pub(crate) fn panel_float(state: State<'_, BackendState>) -> Result<bool, String> {
    saved_float(&state)
}

/// Saves the float choice and applies it to the panel now.
#[tauri::command(async)]
pub(crate) fn panel_set_float(
    app: AppHandle,
    state: State<'_, BackendState>,
    request: crate::rpc::SwitchRequest,
) -> Result<(), String> {
    let on = request.on;
    state.put_setting(PANEL_FLOAT_SETTING, &Value::Bool(on))?;
    apply_float(&app, false, on).map_err(|error| error.to_string())
}

/// With `on`, makes the panel a normal window for setup. The saved float
/// choice does not change. Without it, applies the saved float choice.
#[tauri::command(async)]
pub(crate) fn panel_setup(
    app: AppHandle,
    state: State<'_, BackendState>,
    request: crate::rpc::SwitchRequest,
) -> Result<(), String> {
    let on = request.on;
    let float = saved_float(&state)?;
    apply_float(&app, on, float).map_err(|error| error.to_string())
}

/// Whether September holds the global key, and the key.
#[tauri::command]
pub(crate) fn panel_shortcut(state: State<'_, ShortcutStatus>) -> PanelShortcut {
    state.get()
}

/// Fills the screen with the panel while Present shows, without a new macOS
/// desktop, or gives the panel back its size.
#[tauri::command]
pub(crate) fn panel_present(
    app: AppHandle,
    presentation: State<'_, Presentation>,
    request: crate::rpc::SwitchRequest,
) -> Result<(), String> {
    let present = || -> tauri::Result<()> {
        let panel = panel(&app)?;
        if !request.on {
            return end_presentation(&panel, &presentation);
        }
        let bounds = Bounds {
            size: panel.outer_size()?,
            position: panel.outer_position()?,
        };
        if presentation.begin(bounds) {
            panel.set_simple_fullscreen(true)?;
        }
        Ok(())
    };
    present().map_err(|error| error.to_string())
}

/// Leaves the full screen, and gives the panel the bounds from before Present.
fn end_presentation<R: Runtime>(
    panel: &WebviewWindow<R>,
    presentation: &Presentation,
) -> tauri::Result<()> {
    let bounds = presentation.end();
    panel.set_simple_fullscreen(false)?;
    if let Some(bounds) = bounds {
        panel.set_size(bounds.size)?;
        panel.set_position(bounds.position)?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_global_key_hides_only_a_visible_key_panel() {
        assert_eq!(panel_toggle(true, true), Toggle::Hide);
        assert_eq!(panel_toggle(true, false), Toggle::Show);
        assert_eq!(panel_toggle(false, true), Toggle::Show);
        assert_eq!(panel_toggle(false, false), Toggle::Show);
    }

    #[test]
    fn setup_and_a_normal_window_get_a_dock_icon() {
        assert_eq!(policy(true, true), Policy::Regular);
        assert_eq!(policy(true, false), Policy::Regular);
        assert_eq!(policy(false, true), Policy::Accessory);
        assert_eq!(policy(false, false), Policy::Regular);
    }

    fn bounds(width: u32) -> Bounds {
        Bounds {
            size: PhysicalSize::new(width, 560),
            position: PhysicalPosition::new(10, 20),
        }
    }

    #[test]
    fn a_presentation_keeps_the_bounds_from_before_it_began() {
        let presentation = Presentation::default();
        assert!(presentation.begin(bounds(400)));
        assert!(!presentation.begin(bounds(1440)));

        assert_eq!(presentation.end(), Some(bounds(400)));
        assert_eq!(presentation.end(), None);
    }

    #[test]
    fn the_shortcut_status_says_whether_the_key_is_ours() {
        let shortcut = ShortcutStatus::default();
        assert!(!shortcut.get().registered);

        shortcut.set(true);
        assert!(shortcut.get().registered);
        assert_eq!(shortcut.get().keys, "⌃⌥Space");
    }

    #[test]
    fn the_panel_floats_unless_the_user_turned_it_off() {
        assert!(float_on(None));
        assert!(float_on(Some(&Value::Bool(true))));
        assert!(!float_on(Some(&Value::Bool(false))));
        assert!(float_on(Some(&Value::from("off"))));
    }
}
