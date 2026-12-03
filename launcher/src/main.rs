use futures_util::{SinkExt, StreamExt};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::io::{self, Write};
use std::net::SocketAddr;
use std::sync::Arc;
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::{mpsc, Mutex};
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

fn prompt(label: &str, default: &str) -> String {
    print!("{} [{}]: ", label, default);
    let _ = io::stdout().flush();
    let mut input = String::new();
    if io::stdin().read_line(&mut input).is_ok() {
        let trimmed = input.trim();
        if !trimmed.is_empty() {
            return trimmed.to_string();
        }
    }
    default.to_string()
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

async fn handle_connection(stream: TcpStream, addr: SocketAddr, rooms: Rooms) {
    let ws_stream = match accept_async(stream).await {
        Ok(ws) => ws,
        Err(e) => {
            eprintln!("[WS] Ошибка рукопожатия от {}: {}", addr, e);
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
            println!("[+] {} подключился к комнате '{}'", name, room_id);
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
                println!("[-] {} отключился от '{}'", leaving.info.name, room_id);
                if room.clients.is_empty() {
                    rooms_guard.remove(&room_id);
                } else {
                    let users = get_room_users(room);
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

#[tokio::main]
async fn main() {
    println!("==========================================");
    println!("       RbxTeamCreateRu Server Launcher    ");
    println!("==========================================\n");

    let port = prompt("Порт сервера", "8080");
    let room_id = prompt("ID комнаты", "my-place");
    let password = prompt("Пароль комнаты (Enter — без пароля)", "");

    let local_ip = local_ip_address::local_ip()
        .map(|ip| ip.to_string())
        .unwrap_or_else(|_| "127.0.0.1".to_string());

    let bind_addr = format!("0.0.0.0:{}", port);
    let listener = TcpListener::bind(&bind_addr)
        .await
        .expect("Не удалось запустить сервер на указанном порту");

    let rooms: Rooms = Arc::new(Mutex::new(HashMap::new()));
    if !password.is_empty() || !room_id.is_empty() {
        let mut guard = rooms.lock().await;
        guard.insert(
            room_id.clone(),
            Room {
                password: password.clone(),
                clients: HashMap::new(),
            },
        );
    }

    println!("\n------------------------------------------");
    println!("Сервер запущен! Данные для плагина:");
    println!("  Локальный URL : ws://127.0.0.1:{}", port);
    println!("  URL по сети   : ws://{}:{}", local_ip, port);
    println!("  ID комнаты    : {}", room_id);
    println!(
        "  Пароль        : {}",
        if password.is_empty() { "(нет)" } else { &password }
    );
    println!("------------------------------------------");
    println!("Ожидание подключений... (Ctrl+C для выхода)\n");

    while let Ok((stream, addr)) = listener.accept().await {
        let rooms_clone = Arc::clone(&rooms);
        tokio::spawn(handle_connection(stream, addr, rooms_clone));
    }
}
