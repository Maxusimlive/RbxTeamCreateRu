#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use eframe::egui;
use futures_util::{SinkExt, StreamExt};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::net::SocketAddr;
use std::sync::{Arc, Mutex as StdMutex};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::{mpsc, oneshot, Mutex};
use tokio_tungstenite::accept_async;
use tokio_tungstenite::tungstenite::Message;
use uuid::Uuid;

const COLORS: &[&str] = &[
    "#FF5555", "#50FA7B", "#8BE9FD", "#FFB86C", "#BD93F9", "#FF79C6", "#F1FA8C",
];

#[derive(Clone, Serialize, Deserialize)]
struct UserInfo {
    id: String,
    name: String,
    color: String,
}

struct Client {
    info: UserInfo,
    tx: mpsc::UnboundedSender<String>,
}

struct Room {
    password: String,
    clients: HashMap<String, Client>,
}

type Rooms = Arc<Mutex<HashMap<String, Room>>>;

#[derive(Default)]
struct SharedUiState {
    logs: Vec<String>,
    users: Vec<UserInfo>,
    running: bool,
    status_text: String,
}

fn push_log(ui_state: &Arc<StdMutex<SharedUiState>>, line: String) {
    if let Ok(mut s) = ui_state.lock() {
        s.logs.push(line);
        if s.logs.len() > 200 {
            let drain = s.logs.len() - 200;
            s.logs.drain(0..drain);
        }
    }
}

fn get_room_users(room: &Room) -> Vec<UserInfo> {
    room.clients.values().map(|c| c.info.clone()).collect()
}

fn broadcast(room: &Room, payload: &Value, exclude_id: Option<&str>) {
    let raw = payload.to_string();
    for (id, client) in &room.clients {
        if exclude_id == Some(id.as_str()) {
            continue;
        }
        let _ = client.tx.send(raw.clone());
    }
}

async fn handle_connection(
    stream: TcpStream,
    addr: SocketAddr,
    rooms: Rooms,
    ui_state: Arc<StdMutex<SharedUiState>>,
) {
    let ws_stream = match accept_async(stream).await {
        Ok(ws) => ws,
        Err(e) => {
            push_log(&ui_state, format!("[WS] Ошибка от {}: {}", addr, e));
            return;
        }
    };

    let (mut ws_sender, mut ws_receiver) = ws_stream.split();
    let (tx, mut rx) = mpsc::unbounded_channel::<String>();

    let write_task = tokio::spawn(async move {
        while let Some(msg) = rx.recv().await {
            if ws_sender.send(Message::Text(msg.into())).await.is_err() {
                break;
            }
        }
    });

    let client_id = Uuid::new_v4().to_string();
    let mut current_room_id: Option<String> = None;

    let relay_types: HashSet<&str> = [
        "batch",
        "instance_added",
        "instance_removed",
        "property_changed",
        "selection_changed",
        "chat_message",
        "snapshot_request",
        "snapshot_chunk",
    ]
    .into_iter()
    .collect();

    while let Some(Ok(msg)) = ws_receiver.next().await {
        let text = match msg {
            Message::Text(t) => t.to_string(),
            Message::Close(_) => break,
            _ => continue,
        };

        let mut parsed: Value = match serde_json::from_str(&text) {
            Ok(v) => v,
            Err(_) => {
                let _ = tx.send(json!({ "type": "error", "message": "Invalid JSON" }).to_string());
                continue;
            }
        };

        let msg_type = parsed
            .get("type")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();

        if msg_type == "join" {
            let room_id = parsed
                .get("roomId")
                .and_then(|v| v.as_str())
                .unwrap_or("default")
                .trim()
                .to_string();
            let password = parsed
                .get("password")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            let name = parsed
                .get("name")
                .and_then(|v| v.as_str())
                .unwrap_or("Developer")
                .chars()
                .take(32)
                .collect::<String>();

            let mut rooms_guard = rooms.lock().await;
            let room = rooms_guard.entry(room_id.clone()).or_insert_with(|| Room {
                password: password.clone(),
                clients: HashMap::new(),
            });

            if !room.password.is_empty() && room.password != password {
                let _ = tx.send(
                    json!({
                        "type": "error",
                        "message": "Неверный пароль комнаты"
                    })
                    .to_string(),
                );
                continue;
            }

            let color = COLORS[room.clients.len() % COLORS.len()].to_string();
            let user_info = UserInfo {
                id: client_id.clone(),
                name: name.clone(),
                color: color.clone(),
            };

            room.clients.insert(
                client_id.clone(),
                Client {
                    info: user_info.clone(),
                    tx: tx.clone(),
                },
            );
            current_room_id = Some(room_id.clone());

            let users = get_room_users(room);
            if let Ok(mut s) = ui_state.lock() {
                s.users = users.clone();
            }

            let _ = tx.send(
                json!({
                    "type": "joined",
                    "clientId": client_id,
                    "color": color,
                    "roomId": room_id,
                    "users": users
                })
                .to_string(),
            );

            broadcast(
                room,
                &json!({
                    "type": "presence",
                    "action": "join",
                    "user": user_info,
                    "users": users
                }),
                Some(&client_id),
            );
            push_log(&ui_state, format!("[+] {} подключился к '{}'", name, room_id));
            continue;
        }

        let Some(ref room_id) = current_room_id else {
            let _ = tx.send(json!({ "type": "error", "message": "Not in a room" }).to_string());
            continue;
        };

        if relay_types.contains(msg_type.as_str()) {
            if let Some(obj) = parsed.as_object_mut() {
                obj.insert("senderId".to_string(), Value::String(client_id.clone()));
            }
            let rooms_guard = rooms.lock().await;
            if let Some(room) = rooms_guard.get(room_id) {
                if let Some(target_id) = parsed.get("targetId").and_then(|v| v.as_str()) {
                    if let Some(target_client) = room.clients.get(target_id) {
                        let _ = target_client.tx.send(parsed.to_string());
                        continue;
                    }
                }
                broadcast(room, &parsed, Some(&client_id));
            }
        }
    }

    if let Some(room_id) = current_room_id {
        let mut rooms_guard = rooms.lock().await;
        if let Some(room) = rooms_guard.get_mut(&room_id) {
            if let Some(leaving) = room.clients.remove(&client_id) {
                push_log(
                    &ui_state,
                    format!("[-] {} отключился от '{}'", leaving.info.name, room_id),
                );
                let users = get_room_users(room);
                if let Ok(mut s) = ui_state.lock() {
                    s.users = users.clone();
                }
                if room.clients.is_empty() {
                    rooms_guard.remove(&room_id);
                } else {
                    broadcast(
                        room,
                        &json!({
                            "type": "presence",
                            "action": "leave",
                            "user": leaving.info,
                            "users": users
                        }),
                        None,
                    );
                }
            }
        }
    }

    write_task.abort();
}

struct LauncherApp {
    port: String,
    room_id: String,
    password: String,
    local_ip: String,
    ui_state: Arc<StdMutex<SharedUiState>>,
    shutdown_tx: Option<oneshot::Sender<()>>,
    rt: tokio::runtime::Runtime,
}

impl LauncherApp {
    fn new() -> Self {
        let local_ip = local_ip_address::local_ip()
            .map(|ip| ip.to_string())
            .unwrap_or_else(|_| "127.0.0.1".to_string());

        let ui_state = Arc::new(StdMutex::new(SharedUiState {
            status_text: "Сервер остановлен".to_string(),
            ..Default::default()
        }));

        Self {
            port: "8080".to_string(),
            room_id: "my-place".to_string(),
            password: String::new(),
            local_ip,
            ui_state,
            shutdown_tx: None,
            rt: tokio::runtime::Runtime::new().expect("Tokio runtime"),
        }
    }

    fn start_server(&mut self) {
        if self.shutdown_tx.is_some() {
            return;
        }
        let port = self.port.trim().to_string();
        let room_id = self.room_id.trim().to_string();
        let password = self.password.clone();
        let ui_state = Arc::clone(&self.ui_state);

        let (tx, mut rx) = oneshot::channel::<()>();
        self.shutdown_tx = Some(tx);

        if let Ok(mut s) = ui_state.lock() {
            s.running = true;
            s.status_text = format!("Работает на порту {}", port);
            s.logs.push(format!("[*] Сервер запущен на 0.0.0.0:{}", port));
        }

        self.rt.spawn(async move {
            let bind_addr = format!("0.0.0.0:{}", port);
            let listener = match TcpListener::bind(&bind_addr).await {
                Ok(l) => l,
                Err(e) => {
                    if let Ok(mut s) = ui_state.lock() {
                        s.running = false;
                        s.status_text = format!("Ошибка: {}", e);
                        s.logs.push(format!("[!] Не удалось запустить: {}", e));
                    }
                    return;
                }
            };

            let rooms: Rooms = Arc::new(Mutex::new(HashMap::new()));
            if !room_id.is_empty() {
                let mut guard = rooms.lock().await;
                guard.insert(
                    room_id,
                    Room {
                        password,
                        clients: HashMap::new(),
                    },
                );
            }

            loop {
                tokio::select! {
                    _ = &mut rx => {
                        break;
                    }
                    accept_res = listener.accept() => {
                        if let Ok((stream, addr)) = accept_res {
                            let rooms_clone = Arc::clone(&rooms);
                            let ui_clone = Arc::clone(&ui_state);
                            tokio::spawn(handle_connection(stream, addr, rooms_clone, ui_clone));
                        }
                    }
                }
            }
        });
    }

    fn stop_server(&mut self) {
        if let Some(tx) = self.shutdown_tx.take() {
            let _ = tx.send(());
        }
        if let Ok(mut s) = self.ui_state.lock() {
            s.running = false;
            s.users.clear();
            s.status_text = "Сервер остановлен".to_string();
            s.logs.push("[*] Сервер остановлен".to_string());
        }
    }
}

fn parse_hex_color(hex: &str) -> egui::Color32 {
    let h = hex.trim_start_matches('#');
    if h.len() == 6 {
        if let (Ok(r), Ok(g), Ok(b)) = (
            u8::from_str_radix(&h[0..2], 16),
            u8::from_str_radix(&h[2..4], 16),
            u8::from_str_radix(&h[4..6], 16),
        ) {
            return egui::Color32::from_rgb(r, g, b);
        }
    }
    egui::Color32::from_rgb(0, 132, 255)
}

impl eframe::App for LauncherApp {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        ctx.request_repaint_after(std::time::Duration::from_millis(250));

        let (running, status_text, users, logs) = {
            let s = self.ui_state.lock().unwrap();
            (s.running, s.status_text.clone(), s.users.clone(), s.logs.clone())
        };

        egui::CentralPanel::default().show(ctx, |ui| {
            ui.horizontal(|ui| {
                ui.heading("RbxTeamCreateRu");
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    let dot_color = if running {
                        egui::Color32::from_rgb(80, 220, 120)
                    } else {
                        egui::Color32::from_rgb(210, 60, 70)
                    };
                    ui.colored_label(dot_color, format!("● {}", status_text));
                });
            });

            ui.add_space(8.0);
            ui.separator();
            ui.add_space(8.0);

            egui::Frame::group(ui.style())
                .inner_margin(10.0)
                .show(ui, |ui| {
                    ui.label(egui::RichText::new("Настройки сервера").strong());
                    ui.add_space(6.0);

                    egui::Grid::new("server_settings")
                        .num_columns(2)
                        .spacing([12.0, 8.0])
                        .show(ui, |ui| {
                            ui.label("Порт:");
                            ui.add_enabled(
                                !running,
                                egui::TextEdit::singleline(&mut self.port).desired_width(180.0),
                            );
                            ui.end_row();

                            ui.label("ID комнаты:");
                            ui.add_enabled(
                                !running,
                                egui::TextEdit::singleline(&mut self.room_id).desired_width(180.0),
                            );
                            ui.end_row();

                            ui.label("Пароль:");
                            ui.add_enabled(
                                !running,
                                egui::TextEdit::singleline(&mut self.password)
                                    .password(true)
                                    .hint_text("необязательно")
                                    .desired_width(180.0),
                            );
                            ui.end_row();
                        });

                    ui.add_space(10.0);
                    if running {
                        if ui
                            .add_sized(
                                [ui.available_width(), 32.0],
                                egui::Button::new("Остановить сервер")
                                    .fill(egui::Color32::from_rgb(190, 50, 60)),
                            )
                            .clicked()
                        {
                            self.stop_server();
                        }
                    } else if ui
                        .add_sized(
                            [ui.available_width(), 32.0],
                            egui::Button::new("Запустить сервер")
                                .fill(egui::Color32::from_rgb(0, 122, 204)),
                        )
                        .clicked()
                    {
                        self.start_server();
                    }
                });

            ui.add_space(8.0);

            if running {
                let local_url = format!("ws://127.0.0.1:{}", self.port.trim());
                let net_url = format!("ws://{}:{}", self.local_ip, self.port.trim());

                egui::Frame::group(ui.style())
                    .inner_margin(10.0)
                    .show(ui, |ui| {
                        ui.label(egui::RichText::new("Данные для подключения в плагине").strong());
                        ui.add_space(4.0);

                        for (label, val) in [
                            ("Для вас (локально):", local_url.as_str()),
                            ("Для друзей (сеть/VPN):", net_url.as_str()),
                            ("ID комнаты:", self.room_id.trim()),
                        ] {
                            ui.horizontal(|ui| {
                                ui.label(label);
                                ui.monospace(val);
                                if ui.small_button("Копировать").clicked() {
                                    ui.output_mut(|o| o.copied_text = val.to_string());
                                }
                            });
                        }
                    });

                ui.add_space(8.0);
            }

            ui.columns(2, |cols| {
                cols[0].group(|ui| {
                    ui.label(egui::RichText::new(format!("Участники ({})", users.len())).strong());
                    ui.separator();
                    egui::ScrollArea::vertical()
                        .id_salt("users_scroll")
                        .max_height(130.0)
                        .show(ui, |ui| {
                            if users.is_empty() {
                                ui.weak("Пока никого нет");
                            } else {
                                for u in &users {
                                    ui.horizontal(|ui| {
                                        ui.colored_label(parse_hex_color(&u.color), "●");
                                        ui.label(&u.name);
                                    });
                                }
                            }
                        });
                });

                cols[1].group(|ui| {
                    ui.label(egui::RichText::new("Лог событий").strong());
                    ui.separator();
                    egui::ScrollArea::vertical()
                        .id_salt("logs_scroll")
                        .max_height(130.0)
                        .stick_to_bottom(true)
                        .show(ui, |ui| {
                            for line in &logs {
                                ui.monospace(line);
                            }
                        });
                });
            });
        });
    }
}

fn main() -> eframe::Result<()> {
    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_inner_size([580.0, 520.0])
            .with_min_inner_size([480.0, 440.0]),
        ..Default::default()
    };
    eframe::run_native(
        "RbxTeamCreateRu",
        options,
        Box::new(|_cc| Ok(Box::new(LauncherApp::new()))),
    )
}
