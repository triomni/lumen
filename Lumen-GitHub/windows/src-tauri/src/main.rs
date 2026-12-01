// Lumen for Windows: a thin native shell around the WebGL viewer.
// Rust only does what the web page cannot: file access, dialogs and single-instance handling.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use std::collections::VecDeque;
use std::fs;
use std::path::{Path, PathBuf, MAIN_SEPARATOR};
use std::sync::Mutex;

use serde::Serialize;
use tauri::ipc::{InvokeBody, Request};
use tauri::{AppHandle, Emitter, Manager, State};

/// Files the viewer may need next to a model are indexed up to this depth and count.
const MAX_DEPTH: usize = 3;
const MAX_FILES: usize = 5000;

struct InitialFile(Mutex<Option<String>>);

#[derive(Serialize)]
struct ModelFolder {
    name: String,
    dir: String,
    sep: String,
    size: u64,
    files: Vec<String>,
}

/// Breadth-first listing so that files right next to the model are always included.
fn index_folder(root: &Path) -> Vec<String> {
    let mut files = Vec::new();
    let mut queue = VecDeque::from([(root.to_path_buf(), String::new(), 0usize)]);
    while let Some((dir, prefix, depth)) = queue.pop_front() {
        let Ok(entries) = fs::read_dir(&dir) else { continue };
        for entry in entries.flatten() {
            if files.len() >= MAX_FILES {
                return files;
            }
            let name = entry.file_name().to_string_lossy().into_owned();
            if name.starts_with('.') {
                continue;
            }
            match entry.file_type() {
                Ok(t) if t.is_file() => files.push(format!("{prefix}{name}")),
                Ok(t) if t.is_dir() && depth < MAX_DEPTH => {
                    queue.push_back((entry.path(), format!("{prefix}{name}/"), depth + 1));
                }
                _ => {}
            }
        }
    }
    files
}

/// Opens the model's folder for the asset protocol and returns what is in it.
#[tauri::command]
async fn open_model(app: AppHandle, path: String) -> Result<ModelFolder, String> {
    let file = PathBuf::from(&path);
    let meta = fs::metadata(&file).map_err(|e| e.to_string())?;
    if !meta.is_file() {
        return Err(format!("{path} is not a file"));
    }
    let dir = file.parent().ok_or("the file has no folder")?.to_path_buf();
    app.asset_protocol_scope()
        .allow_directory(&dir, true)
        .map_err(|e| e.to_string())?;
    let listing_dir = dir.clone();
    let files = tauri::async_runtime::spawn_blocking(move || index_folder(&listing_dir))
        .await
        .map_err(|e| e.to_string())?;
    Ok(ModelFolder {
        name: file.file_name().unwrap_or_default().to_string_lossy().into_owned(),
        dir: dir.to_string_lossy().into_owned(),
        sep: MAIN_SEPARATOR.to_string(),
        size: meta.len(),
        files,
    })
}

/// Makes a single file (an HDR panorama) readable through the asset protocol.
#[tauri::command]
fn allow_file(app: AppHandle, path: String) -> Result<(), String> {
    app.asset_protocol_scope()
        .allow_file(&path)
        .map_err(|e| e.to_string())
}

/// Writes a snapshot. The PNG arrives as a raw request body, the target path as a header.
#[tauri::command]
async fn save_file(request: Request<'_>) -> Result<(), String> {
    let InvokeBody::Raw(bytes) = request.body() else {
        return Err("expected binary data".into());
    };
    let header = request
        .headers()
        .get("path")
        .and_then(|v| v.to_str().ok())
        .ok_or("missing target path")?;
    let path = percent_encoding::percent_decode_str(header)
        .decode_utf8()
        .map_err(|e| e.to_string())?;
    let path = PathBuf::from(path.as_ref());
    if !path
        .extension()
        .is_some_and(|e| e.eq_ignore_ascii_case("png"))
    {
        return Err("only PNG files can be written".into());
    }
    fs::write(&path, bytes).map_err(|e| e.to_string())
}

/// The file Lumen was started with ("Open with" / double click), handed out once.
#[tauri::command]
fn take_initial_file(state: State<'_, InitialFile>) -> Option<String> {
    state.0.lock().ok()?.take()
}

fn file_argument(args: &[String], cwd: &Path) -> Option<String> {
    args.iter().skip(1).filter(|a| !a.starts_with('-')).find_map(|a| {
        let p = Path::new(a);
        let full = if p.is_absolute() { p.to_path_buf() } else { cwd.join(p) };
        full.is_file().then(|| full.to_string_lossy().into_owned())
    })
}

fn main() {
    let cwd = std::env::current_dir().unwrap_or_default();
    let args: Vec<String> = std::env::args().collect();
    let initial = file_argument(&args, &cwd);

    tauri::Builder::default()
        // A second launch (e.g. double-clicking another model) reuses the open window.
        .plugin(tauri_plugin_single_instance::init(|app, args, cwd| {
            if let Some(window) = app.get_webview_window("main") {
                let _ = window.unminimize();
                let _ = window.set_focus();
            }
            if let Some(path) = file_argument(&args, Path::new(&cwd)) {
                let _ = app.emit("open-file", path);
            }
        }))
        .plugin(tauri_plugin_dialog::init())
        .manage(InitialFile(Mutex::new(initial)))
        .invoke_handler(tauri::generate_handler![
            open_model,
            allow_file,
            save_file,
            take_initial_file
        ])
        .run(tauri::generate_context!())
        .expect("error while running Lumen");
}
