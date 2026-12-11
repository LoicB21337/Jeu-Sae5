'use strict';

const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const express = require('express');
const bcrypt = require('bcryptjs');
const { Pool } = require('pg');

const {
  PORT = '4000',
  API_KEY = '',
  DB_HOST = '127.0.0.1',
  DB_PORT = '5432',
  DB_USER = 'jeu',
  DB_PASSWORD = '',
  DB_NAME = 'jeu',
} = process.env;

if (!API_KEY) {
  console.error('API_KEY manquante : refus de démarrer.');
  process.exit(1);
}

const pool = new Pool({
  host: DB_HOST,
  port: Number.parseInt(DB_PORT, 10),
  user: DB_USER,
  password: DB_PASSWORD,
  database: DB_NAME,
});

// L'historique des salles n'est pas une donnée du jeu : il va dans un fichier
// de logs, pas dans la base (la table sessions n'existe plus).
const SESSIONS_LOG = process.env.SESSIONS_LOG || path.join(__dirname, 'logs', 'salles.log');
fs.mkdirSync(path.dirname(SESSIONS_LOG), { recursive: true });

const db = {
  ping: () => pool.query('SELECT 1'),

  insertSession: async (s) => {
    const line = JSON.stringify({
      code_salle: s.room_code,
      port: s.port,
      debut: s.started_at,
      fin: s.ended_at,
      duree_s: s.duration_s,
      max_players: s.max_players,
    });
    await fs.promises.appendFile(SESSIONS_LOG, line + '\n');
    return { rows: [{ id: null }] };
  },

  listSessions: async (limit) => {
    let content = '';
    try {
      content = await fs.promises.readFile(SESSIONS_LOG, 'utf8');
    } catch (err) {
      if (err.code !== 'ENOENT') throw err;
    }
    const rows = content
      .split('\n')
      .filter(Boolean)
      .map((line) => {
        try {
          return JSON.parse(line);
        } catch {
          return null;
        }
      })
      .filter(Boolean)
      .sort((a, b) => String(b.fin).localeCompare(String(a.fin)))
      .slice(0, limit);
    return { rows };
  },

  stats: async () => {
    const { rows } = await db.listSessions(Number.MAX_SAFE_INTEGER);
    const count = rows.length;
    const total = rows.reduce((sum, row) => sum + (Number(row.duree_s) || 0), 0);
    return { rows: [{ sessions: count, avg_duration_s: count ? Math.round(total / count) : 0 }] };
  },
};

const app = express();
app.use(express.json());

function safeEqual(a, b) {
  const ba = Buffer.from(String(a));
  const bb = Buffer.from(String(b));
  return ba.length === bb.length && crypto.timingSafeEqual(ba, bb);
}

function requireKey(req, res, next) {
  if (!safeEqual(req.get('x-api-key') || '', API_KEY)) {
    return res.status(401).json({ error: 'unauthorized' });
  }
  next();
}

// ---------------------------------------------------------------------------
// Comptes : pseudo + mot de passe.
// Le mot de passe n'est jamais stocké en clair : seule son empreinte bcrypt
// (players.password_hash) est enregistrée. La vérification se fait ici, en
// Node, jamais en SQL.
// ---------------------------------------------------------------------------

const NICKNAME_MIN = 3;
const NICKNAME_MAX = 20;
const PASSWORD_MIN = 8;
const PASSWORD_MAX_BYTES = 72; // limite de bcrypt

function cleanNickname(value) {
  return typeof value === 'string' ? value.trim() : '';
}

function validNickname(nickname) {
  const length = Array.from(nickname).length;
  return length >= NICKNAME_MIN && length <= NICKNAME_MAX;
}

function validPassword(password) {
  return typeof password === 'string'
    && password.length >= PASSWORD_MIN
    && Buffer.byteLength(password, 'utf8') <= PASSWORD_MAX_BYTES;
}

app.post('/register', requireKey, async (req, res) => {
  const body = req.body || {};
  const nickname = cleanNickname(body.nickname);

  if (!validNickname(nickname)) {
    return res.status(400).json({ error: 'invalid_nickname' });
  }
  if (!validPassword(body.password)) {
    return res.status(400).json({ error: 'invalid_password' });
  }

  try {
    const passwordHash = await bcrypt.hash(body.password, 10);
    const result = await pool.query(
      `INSERT INTO players (nickname, password_hash)
       VALUES ($1, $2)
       RETURNING player_id, nickname`,
      [nickname, passwordHash]
    );
    return res.status(201).json({
      player_id: result.rows[0].player_id,
      nickname: result.rows[0].nickname,
    });
  } catch (err) {
    if (err.code === '23505') return res.status(409).json({ error: 'nickname_taken' });
    if (err.code === '23514' || err.code === '22001') {
      return res.status(400).json({ error: 'invalid_nickname' });
    }
    console.error(err);
    return res.status(500).json({ error: 'db_error' });
  }
});

// ---------------------------------------------------------------------------
// Progression des duos.
// Un duo est identifié par ses deux joueurs, dans n'importe quel ordre.
// La progression est dérivée des niveaux réellement réussis (completions).
// ---------------------------------------------------------------------------

const ORDERED_LEVELS_SQL = `
  SELECT o.level_id,
         o.world_id,
         o.world_name,
         o.world_display_order,
         o.level_number,
         o.level_name,
         o.scene_code,
         (ROW_NUMBER() OVER (ORDER BY o.world_display_order, o.level_number))::int AS ordinal
  FROM ordered_levels_v o
`;

function positiveInt(value) {
  const n = Number(value);
  return Number.isInteger(n) && n > 0 ? n : null;
}

function duoPlayerIds(body) {
  const first = positiveInt(body.player1_id);
  const second = positiveInt(body.player2_id);
  if (first === null || second === null || first === second) return null;
  return [first, second];
}

// GET /progress : état de progression d'un duo et niveaux disponibles.
app.get('/progress', requireKey, async (req, res) => {
  const ids = duoPlayerIds(req.query);
  if (!ids) return res.status(400).json({ error: 'invalid_players' });

  try {
    const { rows: duoRows } = await pool.query(
      'SELECT get_duo($1, $2) AS duo_id',
      ids
    );
    const duoId = duoRows[0].duo_id;

    const { rows } = await pool.query(
      `WITH ordered_levels AS (${ORDERED_LEVELS_SQL})
       SELECT ol.level_id,
              ol.world_id,
              ol.world_name,
              ol.world_display_order,
              ol.level_number,
              ol.level_name,
              ol.scene_code,
              ol.ordinal,
              EXISTS (
                SELECT 1 FROM completions c
                WHERE c.duo_id = $1 AND c.level_id = ol.level_id
              ) AS reached
       FROM ordered_levels ol
       ORDER BY ol.ordinal`,
      [duoId]
    );

    const maxReached = rows.reduce(
      (max, row) => (row.reached ? Math.max(max, row.ordinal) : max),
      0
    );
    // Le niveau suivant le dernier complété est jouable (niveau 1 toujours dispo).
    const availableUpTo = Math.max(1, maxReached + 1);
    const levels = rows.map((row) => ({
      level_id: row.level_id,
      world_id: row.world_id,
      world_name: row.world_name,
      world_display_order: row.world_display_order,
      level_number: row.level_number,
      level_name: row.level_name,
      scene_code: row.scene_code,
      ordinal: row.ordinal,
      reached: row.reached,
      available: row.ordinal <= availableUpTo,
    }));

    return res.json({ duo_id: duoId, max_reached_level: maxReached, levels });
  } catch (err) {
    console.error(err);
    return res.status(500).json({ error: 'db_error' });
  }
});

// POST /completions : enregistre une réussite de niveau avec le temps réel.
// Le déblocage du niveau suivant est déduit des complétions (best_times_v /
// unlocked_levels_v) : on ne stocke plus de temps factice au chargement.
app.post('/completions', requireKey, async (req, res) => {
  const body = req.body || {};
  const ids = duoPlayerIds(body);
  const sceneCode = typeof body.scene_code === 'string' ? body.scene_code.trim() : '';
  const timeMs = positiveInt(body.time_ms);

  if (!ids || !sceneCode || sceneCode.length > 100 || timeMs === null) {
    return res.status(400).json({ error: 'invalid_body' });
  }

  let pastPlayerId = positiveInt(body.past_player_id);
  if (pastPlayerId === null || !ids.includes(pastPlayerId)) {
    pastPlayerId = ids[0];
  }

  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    await client.query('SELECT set_config($1, $2, true)', [
      'app.player_id',
      String(pastPlayerId),
    ]);

    const { rows: duoRows } = await client.query(
      'SELECT get_duo($1, $2) AS duo_id',
      ids
    );
    const duoId = duoRows[0].duo_id;

    const { rows } = await client.query(
      'SELECT record_completion($1, $2, $3, $4) AS best_time_ms',
      [duoId, sceneCode, timeMs, pastPlayerId]
    );

    const { rows: progressRows } = await client.query(
      `WITH ordered_levels AS (${ORDERED_LEVELS_SQL}),
       reached AS (
         SELECT max(ol.ordinal)::int AS max_reached
         FROM ordered_levels ol
         JOIN completions c ON c.level_id = ol.level_id
         WHERE c.duo_id = $1
       )
       SELECT coalesce((SELECT max_reached FROM reached), 0) AS max_reached`,
      [duoId]
    );

    await client.query('COMMIT');
    return res.status(201).json({
      duo_id: duoId,
      max_reached_level: progressRows[0].max_reached,
      best_time_ms: rows[0].best_time_ms,
    });
  } catch (err) {
    await client.query('ROLLBACK').catch(() => {});
    if (err.code === '23514') {
      // Contrainte CHECK (temps) ou trigger "niveau non débloqué".
      const msg = /débloqué/.test(err.message || '') ? 'level_locked' : 'invalid_time';
      return res.status(409).json({ error: msg });
    }
    if (err.code === 'P0002') {
      return res.status(404).json({ error: 'level_not_found' });
    }
    console.error(err);
    return res.status(500).json({ error: 'db_error' });
  } finally {
    client.release();
  }
});

// GET /rankings : classement d'un niveau par meilleur temps (vue level_rankings_v).
app.get('/rankings', requireKey, async (req, res) => {
  const sceneCode = typeof req.query.scene_code === 'string' ? req.query.scene_code.trim() : '';
  const limit = Math.min(Math.max(Number.parseInt(req.query.limit, 10) || 50, 1), 200);
  if (!sceneCode || sceneCode.length > 100) {
    return res.status(400).json({ error: 'invalid_scene' });
  }

  try {
    const { rows } = await pool.query(
      `SELECT ranking,
              first_player_nickname,
              second_player_nickname,
              best_time_ms,
              completion_count
       FROM level_rankings_v
       WHERE scene_code = $1
       ORDER BY ranking, best_time_ms
       LIMIT $2`,
      [sceneCode, limit]
    );
    return res.json({ scene_code: sceneCode, rankings: rows });
  } catch (err) {
    console.error(err);
    return res.status(500).json({ error: 'db_error' });
  }
});

app.post('/login', requireKey, async (req, res) => {
  const body = req.body || {};
  const nickname = cleanNickname(body.nickname);

  if (!nickname || typeof body.password !== 'string' || body.password.length === 0) {
    return res.status(400).json({ error: 'invalid_credentials' });
  }

  try {
    const { rows } = await pool.query(
      `SELECT player_id, nickname, password_hash
       FROM players
       WHERE lower(nickname) = lower($1)`,
      [nickname]
    );
    if (rows.length === 0) {
      return res.status(401).json({ error: 'invalid_credentials' });
    }

    const player = rows[0];
    if (!player.password_hash) {
      return res.status(401).json({ error: 'no_password' });
    }

    const ok = await bcrypt.compare(body.password, player.password_hash);
    if (!ok) {
      return res.status(401).json({ error: 'invalid_credentials' });
    }

    // Met à jour la date de dernière connexion et l'audit dans la même
    // transaction, avec le joueur comme auteur (set_config est local à la
    // transaction : il faut donc le même client).
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      await client.query('SELECT set_config($1, $2, true)', [
        'app.player_id',
        String(player.player_id),
      ]);
      await client.query(
        'UPDATE players SET last_login_date = now() WHERE player_id = $1',
        [player.player_id]
      );
      await client.query('COMMIT');
    } catch (err) {
      await client.query('ROLLBACK');
      throw err;
    } finally {
      client.release();
    }

    return res.json({ player_id: player.player_id, nickname: player.nickname });
  } catch (err) {
    console.error(err);
    return res.status(500).json({ error: 'db_error' });
  }
});

app.get('/health', async (_req, res) => {
  try {
    await db.ping();
    res.json({ ok: true });
  } catch (err) {
    res.status(503).json({ ok: false, error: err.message });
  }
});

app.post('/sessions', requireKey, async (req, res) => {
  const b = req.body || {};
  const valid =
    typeof b.room_code === 'string' && b.room_code.length > 0 && b.room_code.length <= 8 &&
    Number.isInteger(b.port) &&
    !Number.isNaN(Date.parse(b.started_at)) &&
    !Number.isNaN(Date.parse(b.ended_at)) &&
    Number.isInteger(b.duration_s) && b.duration_s >= 0 &&
    Number.isInteger(b.max_players);
  if (!valid) return res.status(400).json({ error: 'invalid_body' });

  try {
    const result = await db.insertSession(b);
    res.status(201).json({ id: result.rows[0].id });
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'db_error' });
  }
});

app.get('/sessions', requireKey, async (req, res) => {
  const limit = Math.min(Math.max(Number.parseInt(req.query.limit, 10) || 50, 1), 200);
  try {
    res.json((await db.listSessions(limit)).rows);
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'db_error' });
  }
});

app.get('/stats', requireKey, async (_req, res) => {
  try {
    res.json((await db.stats()).rows[0]);
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'db_error' });
  }
});

app.listen(Number.parseInt(PORT, 10), () => console.log(`API services sur le port ${PORT}`));
