import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { WebSocket } from 'ws';

const PORT = 18080;
const serverProc = spawn('node', ['index.js'], {
  env: { ...process.env, PORT: String(PORT), HOST: '127.0.0.1' },
  stdio: ['ignore', 'pipe', 'pipe'],
});

await new Promise((resolve, reject) => {
  const timer = setTimeout(() => reject(new Error('Server start timeout')), 5000);
  serverProc.stdout.on('data', (chunk) => {
    if (chunk.toString().includes('listening')) {
      clearTimeout(timer);
      resolve();
    }
  });
  serverProc.stderr.on('data', (chunk) => {
    console.error(chunk.toString());
  });
});

function connectClient() {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(`ws://127.0.0.1:${PORT}`);
    ws.once('open', () => resolve(ws));
    ws.once('error', reject);
  });
}

function nextMessage(ws) {
  return new Promise((resolve) => {
    ws.once('message', (data) => resolve(JSON.parse(data.toString())));
  });
}

try {
  const c1 = await connectClient();
  const c2 = await connectClient();

  const p1 = nextMessage(c1);
  c1.send(JSON.stringify({ type: 'join', roomId: 'test-room', password: '123', name: 'Alice' }));
  const j1 = await p1;
  assert.equal(j1.type, 'joined');
  assert.equal(j1.users.length, 1);

  const p1Presence = nextMessage(c1);
  const p2 = nextMessage(c2);
  c2.send(JSON.stringify({ type: 'join', roomId: 'test-room', password: '123', name: 'Bob' }));
  const j2 = await p2;
  const pres = await p1Presence;
  assert.equal(j2.type, 'joined');
  assert.equal(j2.users.length, 2);
  assert.equal(pres.type, 'presence');
  assert.equal(pres.action, 'join');

  const p2Prop = nextMessage(c2);
  c1.send(
    JSON.stringify({
      type: 'property_changed',
      path: ['Workspace', 'Part'],
      property: 'Name',
      value: { __type: 'string', v: 'SyncedPart' },
    })
  );
  const propMsg = await p2Prop;
  assert.equal(propMsg.type, 'property_changed');
  assert.equal(propMsg.senderId, j1.clientId);
  assert.equal(propMsg.value.v, 'SyncedPart');

  // Test targeted snapshot_chunk
  const p1Chunk = nextMessage(c1);
  c2.send(
    JSON.stringify({
      type: 'snapshot_chunk',
      targetId: j1.clientId,
      chunkIndex: 1,
      totalChunks: 1,
      items: [{ syncId: 'abc', className: 'Part' }],
    })
  );
  const chunkMsg = await p1Chunk;
  assert.equal(chunkMsg.type, 'snapshot_chunk');
  assert.equal(chunkMsg.chunkIndex, 1);
  assert.equal(chunkMsg.items.length, 1);

  c1.close();
  c2.close();
  console.log('ALL SERVER TESTS PASSED');
} finally {
  serverProc.kill();
}
