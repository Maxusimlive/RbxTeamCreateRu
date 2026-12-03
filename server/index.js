import http from 'node:http';
import { randomUUID } from 'node:crypto';
import { WebSocketServer } from 'ws';

const PORT = Number(process.env.PORT || 8080);
const HOST = process.env.HOST || '0.0.0.0';

const COLORS = [
  '#FF5555',
  '#50FA7B',
  '#8BE9FD',
  '#FFB86C',
  '#BD93F9',
  '#FF79C6',
  '#F1FA8C',
];

/** @type {Map<string, { password: string, clients: Map<string, any> }>} */
const rooms = new Map();

function getRoomUsers(room) {
  return Array.from(room.clients.values()).map((c) => ({
    id: c.id,
    name: c.name,
    color: c.color,
  }));
}

function broadcast(room, payload, excludeId = null) {
  const raw = JSON.stringify(payload);
  for (const [id, client] of room.clients.entries()) {
    if (id !== excludeId && client.ws.readyState === 1) {
      client.ws.send(raw);
    }
  }
}

const server = http.createServer((req, res) => {
  if (req.url === '/health') {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(
      JSON.stringify({
        ok: true,
        rooms: rooms.size,
      })
    );
    return;
  }
  res.writeHead(200, { 'Content-Type': 'text/plain; charset=utf-8' });
  res.end('RbxTeamCreateRu WebSocket Relay Server\n');
});

const wss = new WebSocketServer({ server });

wss.on('connection', (ws) => {
  const clientId = randomUUID();
  let currentRoomId = null;

  ws.on('message', (data) => {
    let msg;
    try {
      msg = JSON.parse(data.toString());
    } catch {
      ws.send(JSON.stringify({ type: 'error', message: 'Invalid JSON' }));
      return;
    }

    if (msg.type === 'join') {
      const roomId = String(msg.roomId || 'default').trim();
      const password = String(msg.password || '');
      const name = String(msg.name || 'Developer').slice(0, 32);

      let room = rooms.get(roomId);
      if (!room) {
        room = { password, clients: new Map() };
        rooms.set(roomId, room);
      } else if (room.password && room.password !== password) {
        ws.send(
          JSON.stringify({
            type: 'error',
            message: 'Неверный пароль комнаты',
          })
        );
        return;
      }

      const color = COLORS[room.clients.size % COLORS.length];
      const client = { id: clientId, name, color, ws };
      room.clients.set(clientId, client);
      currentRoomId = roomId;

      ws.send(
        JSON.stringify({
          type: 'joined',
          clientId,
          color,
          roomId,
          users: getRoomUsers(room),
        })
      );

      broadcast(
        room,
        {
          type: 'presence',
          action: 'join',
          user: { id: clientId, name, color },
          users: getRoomUsers(room),
        },
        clientId
      );
      return;
    }

    if (!currentRoomId) {
      ws.send(JSON.stringify({ type: 'error', message: 'Not in a room' }));
      return;
    }

    const room = rooms.get(currentRoomId);
    if (!room) return;

    // Relay collaboration events to everyone else in the room
    const relayTypes = new Set([
      'batch',
      'instance_added',
      'instance_removed',
      'property_changed',
      'selection_changed',
      'chat_message',
      'snapshot_request',
      'snapshot_chunk',
    ]);

    if (relayTypes.has(msg.type)) {
      const outgoing = { ...msg, senderId: clientId };
      if (msg.targetId && room.clients.has(msg.targetId)) {
        const target = room.clients.get(msg.targetId);
        if (target.ws.readyState === 1) {
          target.ws.send(JSON.stringify(outgoing));
        }
      } else {
        broadcast(room, outgoing, clientId);
      }
    }
  });

  ws.on('close', () => {
    if (!currentRoomId) return;
    const room = rooms.get(currentRoomId);
    if (!room) return;

    const leaving = room.clients.get(clientId);
    room.clients.delete(clientId);

    if (room.clients.size === 0) {
      rooms.delete(currentRoomId);
    } else if (leaving) {
      broadcast(room, {
        type: 'presence',
        action: 'leave',
        user: { id: leaving.id, name: leaving.name, color: leaving.color },
        users: getRoomUsers(room),
      });
    }
  });
});

server.listen(PORT, HOST, () => {
  console.log(`RbxTeamCreateRu server listening on ws://${HOST}:${PORT}`);
});
