'use strict';

const express = require('express');
const readline = require('readline');
const { spawn } = require('child_process');

const {
  PORT = '3000',
  // 127.0.0.1 quand un proxy HTTPS (Caddy) est devant l'orchestrateur
  LISTEN_HOST = '0.0.0.0',
  PUBLIC_HOST = '127.0.0.1',
  GODOT_BIN = 'godot',
  GODOT_PROJECT = '/home/ubuntu/jeu-project',
  PORT_MIN = '7778',
  PORT_MAX = '7799',
  SERVICES_URL = '',
  API_KEY = '',
  READY_TIMEOUT_MS = '10000',
  EMPTY_GRACE_MS = '30000',     
  IDLE_TIMEOUT_MS = '300000',  
  MAX_LIFETIME_MS = '7200000', 
  // Nombre de salles préchauffées, prêtes à être attribuées sans attendre le
  // démarrage de Godot. 0 désactive la réserve (comportement d'origine).
  WARM_ROOMS = '1',
  WARM_RETRY_MS = '30000',
} = process.env;

const MAX_PLAYERS = 2;
const num = (v) => Number.parseInt(v, 10);

/**
 * Salles attribuées : code -> room.
 * Les salles préchauffées n'ont pas encore de code et ne sont donc pas
 * rejoignables : elles vivent dans `warmRooms` jusqu'à leur attribution.
 * room = { code, port, proc, players, maxPlayers, everJoined, createdAt,
 *          spawnedAt, startedAt, ready, readyAt, warm, closed, timers, readyWaiters }
 */
const rooms = new Map();
const warmRooms = [];
let warmSpawnFailures = 0;
let warmRefillTimer = null;
let shuttingDown = false;

function allRooms() {
  return [...rooms.values(), ...warmRooms];
}

const ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
function newCode() {
  for (let attempt = 0; attempt < 100; attempt++) {
    let code = '';
    for (let i = 0; i < 4; i++) code += ALPHABET[Math.floor(Math.random() * ALPHABET.length)];
    if (!rooms.has(code)) return code;
  }
  throw new Error('no_code');
}

function freePort() {
  const used = new Set(allRooms().map((r) => r.port));
  for (let p = num(PORT_MIN); p <= num(PORT_MAX); p++) if (!used.has(p)) return p;
  return null;
}

function log(room, msg) {
  const label = room && room.code ? room.code : room && room.warm ? 'warm' : 'orch';
  console.log(`[${label}] ${msg}`);
}

function createRoom({ warm = false } = {}) {
  const port = freePort();
  if (port === null) return null;

  const room = {
    code: warm ? null : newCode(),
    port,
    proc: null,
    players: 0,
    maxPlayers: MAX_PLAYERS,
    everJoined: false,
    createdAt: new Date(),
    spawnedAt: Date.now(),
    startedAt: null,
    ready: false,
    readyAt: null,
    warm,
    closed: false,
    timers: {},
    readyWaiters: [],
  };

  const proc = spawn(
    GODOT_BIN,
    ['--headless', '--path', GODOT_PROJECT, '-s', 'res://Scripts/server.gd', '--', `--port=${port}`],
    { stdio: ['ignore', 'pipe', 'pipe'] }
  );
  room.proc = proc;
  if (warm) {
    warmRooms.push(room);
    log(room, `salle préchauffée, Godot pid=${proc.pid} port UDP ${port}`);
  } else {
    rooms.set(room.code, room);
    log(room, `salle créée, Godot pid=${proc.pid} port UDP ${port}`);
  }

  // Dernières lignes émises par Godot : affichées s'il s'arrête de lui-même
  room.tail = [];
  const keep = (line) => { room.tail.push(line); if (room.tail.length > 40) room.tail.shift(); };
  readline.createInterface({ input: proc.stdout }).on('line', (line) => { keep(line); onGodotLine(room, line); });
  readline.createInterface({ input: proc.stderr }).on('line', (line) => { keep(line); log(room, `stderr: ${line}`); });
  proc.on('error', (err) => {
    log(room, `impossible de lancer Godot : ${err.message}`);
    closeRoom(room, 'spawn_error');
  });
  // 'close' (et non 'exit') : émis après la lecture complète de la sortie, rien n'est perdu
  proc.on('close', (code, signal) => {
    const abnormal = !room.closed && (signal !== null || (code !== 0 && code !== null));
    log(room, `Godot terminé (code=${code}, signal=${signal})`);
    if (abnormal) {
      log(room, `Godot s'est arrêté seul. Dernières lignes de sa sortie (${room.tail.length}) :`);
      if (room.tail.length === 0) log(room, '  (aucune sortie : voir DIAGNOSTIC.md)');
      room.tail.forEach((l) => log(room, `  | ${l}`));
    }
    closeRoom(room, 'process_exit');
  });

  // Une salle préchauffée n'a pas de délai "vide" : il ne s'écoule qu'à partir
  // de son attribution, sinon la réserve se fermerait toute seule au bout de
  // EMPTY_GRACE_MS. Le délai de durée de vie maximum reste appliqué.
  if (!warm) {
    room.timers.idle = setTimeout(() => {
      if (!room.everJoined) closeRoom(room, 'idle_timeout');
    }, num(IDLE_TIMEOUT_MS));
  }
  room.timers.lifetime = setTimeout(() => closeRoom(room, 'max_lifetime'), num(MAX_LIFETIME_MS));

  return room;
}

// Maintient `WARM_ROOMS` salles prêtes en réserve. En cas d'échec de démarrage,
// on attend avant de réessayer pour ne pas lancer Godot en boucle.
function ensureWarmPool() {
  if (shuttingDown) return;
  const target = Math.max(0, num(WARM_ROOMS) || 0);
  if (warmRooms.length >= target) return;

  if (warmSpawnFailures > 0) {
    if (warmRefillTimer) return;
    const delay = num(WARM_RETRY_MS) * Math.min(warmSpawnFailures, 4);
    warmRefillTimer = setTimeout(() => {
      warmRefillTimer = null;
      ensureWarmPool();
    }, delay);
    warmRefillTimer.unref?.();
    return;
  }

  while (warmRooms.length < target) {
    if (!createRoom({ warm: true })) break; // plus de port libre
  }
}

// Transforme une salle préchauffée (sans code, non rejoignable) en salle
// publique. Elle est déjà démarrée : le client n'attend pas le boot de Godot.
function assignWarmRoom() {
  while (warmRooms.length > 0) {
    const room = warmRooms.shift();
    if (room.closed) continue;
    room.warm = false;
    room.code = newCode();
    rooms.set(room.code, room);
    clearTimeout(room.timers.idle);
    room.timers.idle = setTimeout(() => {
      if (!room.everJoined) closeRoom(room, 'idle_timeout');
    }, num(IDLE_TIMEOUT_MS));
    log(room, `salle préchauffée attribuée (port UDP ${room.port})`);
    ensureWarmPool();
    return room;
  }
  return null;
}

function markReady(room) {
  if (room.ready) return;
  room.ready = true;
  room.readyAt = new Date();
  if (room.warm) warmSpawnFailures = 0;
  const waiters = room.readyWaiters.splice(0);
  waiters.forEach(({ resolve, timer }) => {
    clearTimeout(timer);
    resolve(true);
  });
  const elapsed = room.spawnedAt ? Date.now() - room.spawnedAt : 0;
  log(room, `Godot prêt en ${elapsed} ms`);
}

function onGodotLine(room, line) {
  // Deux marqueurs sont acceptés : l'ancien message lisible et le marqueur
  // explicite "READY port=..." émis par server.gd. Le second est prioritaire
  // dans le code Godot, mais l'ancien reste utile si le serveur n'est pas à jour.
  if (/Serveur démarré sur le port/.test(line) || /^READY\b/.test(line)) {
    markReady(room);
  }
  let m = line.match(/Joueur connecté : \d+ \((\d+)\/(\d+)\)/);
  if (m) {
    // Filet de sécurité : si le marqueur de readiness a été manqué mais qu'un
    // joueur arrive, le serveur est forcément opérationnel.
    markReady(room);
    room.players = num(m[1]);
    if (!room.everJoined) {
      room.everJoined = true;
      room.startedAt = new Date();
    }
    clearTimeout(room.timers.empty);
    log(room, `joueur connecté (${room.players}/${room.maxPlayers})`);
    return;
  }
  m = line.match(/Joueur déconnecté : \d+ \((\d+)\/(\d+)\)/);
  if (m) {
    room.players = num(m[1]);
    log(room, `joueur déconnecté (${room.players}/${room.maxPlayers})`);
    if (room.players === 0) {
      room.timers.empty = setTimeout(() => closeRoom(room, 'empty'), num(EMPTY_GRACE_MS));
    }
  }
}

function waitReady(room) {
  if (room.ready) return Promise.resolve(true);
  return new Promise((resolve) => {
    const waiter = { resolve, timer: null };
    waiter.timer = setTimeout(() => {
      // Le processus est peut-être simplement lent : on retire ce waiter pour
      // ne pas le résoudre une seconde fois si "READY" arrive plus tard.
      room.readyWaiters = room.readyWaiters.filter((w) => w !== waiter);
      resolve(false);
    }, num(READY_TIMEOUT_MS));
    room.readyWaiters.push(waiter);
  });
}

async function closeRoom(room, reason) {
  if (room.closed) return;
  room.closed = true;
  Object.values(room.timers).forEach(clearTimeout);
  // Ne pas laisser POST /rooms attendre le timeout complet si le processus meurt.
  const waiters = room.readyWaiters.splice(0);
  waiters.forEach(({ resolve, timer }) => {
    clearTimeout(timer);
    resolve(false);
  });
  if (room.code) rooms.delete(room.code);
  const warmIndex = warmRooms.indexOf(room);
  if (warmIndex !== -1) warmRooms.splice(warmIndex, 1);
  if (room.proc && room.proc.exitCode === null) room.proc.kill('SIGTERM');
  log(room, `salle fermée (${reason})`);

  // Une réserve qui n'a jamais réussi à démarrer ne doit pas être relancée en
  // boucle : ensureWarmPool appliquera un délai de reprise.
  if (room.warm && !room.ready) warmSpawnFailures++;
  ensureWarmPool();

  if (room.everJoined) await reportSession(room);
}

async function reportSession(room) {
  if (!SERVICES_URL) return;
  const endedAt = new Date();
  const body = {
    room_code: room.code,
    port: room.port,
    started_at: room.startedAt.toISOString(),
    ended_at: endedAt.toISOString(),
    duration_s: Math.round((endedAt - room.startedAt) / 1000),
    max_players: room.maxPlayers,
  };
  try {
    const res = await fetch(`${SERVICES_URL}/sessions`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'x-api-key': API_KEY },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(5000),
    });
    log(room, `session envoyée à l'API services (HTTP ${res.status})`);
  } catch (err) {
    log(room, `échec d'envoi de la session : ${err.message}`);
  }
}

const app = express();
app.use(express.json());

// ---------------------------------------------------------------------------
// Comptes : le client ne connaît pas l'API_KEY. L'orchestrateur relaie les
// requêtes de connexion / inscription vers l'API services.
// ---------------------------------------------------------------------------

async function proxyAuth(path, req, res) {
  if (!SERVICES_URL) {
    return res.status(503).json({ error: 'services_unavailable' });
  }
  try {
    const upstream = await fetch(`${SERVICES_URL}${path}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'x-api-key': API_KEY },
      body: JSON.stringify(req.body || {}),
      signal: AbortSignal.timeout(5000),
    });
    const text = await upstream.text();
    res.status(upstream.status);
    if (!text) return res.end();
    try {
      return res.json(JSON.parse(text));
    } catch {
      return res.send(text);
    }
  } catch (err) {
    log(null, `échec ${path} : ${err.message}`);
    return res.status(502).json({ error: 'services_unreachable' });
  }
}

app.post('/login', (req, res) => proxyAuth('/login', req, res));
app.post('/register', (req, res) => proxyAuth('/register', req, res));

// Progression des duos : même relais que les comptes, l'API_KEY reste côté
// serveur. Les paramètres GET (les deux joueurs) sont transmis tels quels.
async function proxyProgress(req, res, method) {
  if (!SERVICES_URL) {
    return res.status(503).json({ error: 'services_unavailable' });
  }
  const queryIndex = req.originalUrl.indexOf('?');
  const query = queryIndex === -1 ? '' : req.originalUrl.slice(queryIndex);
  try {
    const upstream = await fetch(`${SERVICES_URL}/progress${query}`, {
      method,
      headers: { 'Content-Type': 'application/json', 'x-api-key': API_KEY },
      body: method === 'POST' ? JSON.stringify(req.body || {}) : undefined,
      signal: AbortSignal.timeout(5000),
    });
    const text = await upstream.text();
    res.status(upstream.status);
    if (!text) return res.end();
    try {
      return res.json(JSON.parse(text));
    } catch {
      return res.send(text);
    }
  } catch (err) {
    log(null, `échec /progress : ${err.message}`);
    return res.status(502).json({ error: 'services_unreachable' });
  }
}

app.get('/progress', (req, res) => proxyProgress(req, res, 'GET'));
app.post('/progress', (req, res) => proxyProgress(req, res, 'POST'));

// Complétions (temps réel) et classements : même relais transparent.
async function proxyServices(req, res, path, method) {
  if (!SERVICES_URL) {
    return res.status(503).json({ error: 'services_unavailable' });
  }
  const queryIndex = req.originalUrl.indexOf('?');
  const query = queryIndex === -1 ? '' : req.originalUrl.slice(queryIndex);
  try {
    const upstream = await fetch(`${SERVICES_URL}${path}${query}`, {
      method,
      headers: { 'Content-Type': 'application/json', 'x-api-key': API_KEY },
      body: method === 'POST' ? JSON.stringify(req.body || {}) : undefined,
      signal: AbortSignal.timeout(5000),
    });
    const text = await upstream.text();
    res.status(upstream.status);
    if (!text) return res.end();
    try {
      return res.json(JSON.parse(text));
    } catch {
      return res.send(text);
    }
  } catch (err) {
    log(null, `échec ${path} : ${err.message}`);
    return res.status(502).json({ error: 'services_unreachable' });
  }
}

app.post('/completions', (req, res) => proxyServices(req, res, '/completions', 'POST'));
app.get('/rankings', (req, res) => proxyServices(req, res, '/rankings', 'GET'));
app.get('/leaderboard', (req, res) => proxyServices(req, res, '/leaderboard', 'GET'));
app.get('/history', (req, res) => proxyServices(req, res, '/history', 'GET'));

const roomInfo = (r) => ({ code: r.code, host: PUBLIC_HOST, port: r.port, ready: r.ready });

app.get('/health', (_req, res) => res.json({ ok: true, rooms: rooms.size, warm: warmRooms.length }));

app.get('/rooms', (_req, res) =>
  res.json([...rooms.values()].map((r) => ({ code: r.code, players: r.players, max_players: r.maxPlayers })))
);

app.post('/rooms', async (_req, res) => {
  // Priorité à la réserve : elle est déjà démarrée, donc le client obtient sa
  // salle sans payer le lancement de Godot.
  let room = assignWarmRoom();
  const fromWarm = room !== null;

  if (!room) {
    try {
      room = createRoom();
    } catch (err) {
      return res.status(500).json({ error: err.message });
    }
  }
  if (!room) return res.status(503).json({ error: 'no_free_port' });

  const waitStartedAt = Date.now();
  const ok = await waitReady(room);
  const waitMs = Date.now() - waitStartedAt;
  if (room.closed) return res.status(500).json({ error: 'server_failed_to_start' });
  if (!ok) {
    log(room, `pas de signal "prêt" après ${waitMs} ms, on renvoie quand même la salle`);
  } else {
    log(room, `salle prête pour le client en ${waitMs} ms${fromWarm ? ' (réserve préchauffée)' : ''}`);
  }
  res.status(200).json(roomInfo(room));
});

app.post('/rooms/:code/join', (req, res) => {
  const room = rooms.get(String(req.params.code).toUpperCase());
  if (!room || room.closed) return res.status(404).json({ error: 'room_not_found' });
  if (room.players >= room.maxPlayers) return res.status(409).json({ error: 'room_full' });
  res.json(roomInfo(room));
});

const server = app.listen(num(PORT), LISTEN_HOST, () => {
  console.log(`Orchestrateur sur ${LISTEN_HOST}:${PORT} (hôte public ${PUBLIC_HOST}, UDP ${PORT_MIN}-${PORT_MAX})`);
  ensureWarmPool();
});

function shutdown() {
  shuttingDown = true;
  if (warmRefillTimer) clearTimeout(warmRefillTimer);
  console.log('Arrêt : fermeture des salles…');
  for (const room of allRooms()) {
    room.closed = true;
    Object.values(room.timers).forEach(clearTimeout);
    if (room.proc && room.proc.exitCode === null) room.proc.kill('SIGTERM');
  }
  server.close(() => process.exit(0));
  setTimeout(() => process.exit(0), 2000).unref();
}
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
