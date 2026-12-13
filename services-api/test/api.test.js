'use strict';

// Tests HTTP de l'API services.
//
// Prérequis : une base PostgreSQL vide (schéma appliqué, sans données de
// référence). Les tests créent leurs propres joueurs, monde et niveaux, puis
// les suppriment à la fin. Ils refusent de tourner sur une base non vide pour
// ne jamais abîmer des données de jeu.
//
// En local, avec la base de test du README :
//   DB_PASSWORD=jeu_test DB_NAME=jeu_test npm test
//
// En CI, les variables DB_* et API_KEY sont fournies par le job.

const fs = require('fs');
const os = require('os');
const path = require('path');
const assert = require('node:assert/strict');
const { test, before, after } = require('node:test');

const API_KEY = process.env.API_KEY || 'cle_de_test_ci';
process.env.API_KEY = API_KEY;
process.env.DB_HOST = process.env.DB_HOST || '127.0.0.1';
process.env.DB_PORT = process.env.DB_PORT || '5432';
process.env.DB_USER = process.env.DB_USER || 'jeu';
process.env.DB_PASSWORD = process.env.DB_PASSWORD || 'jeu_test';
process.env.DB_NAME = process.env.DB_NAME || 'jeu_test';

const SESSIONS_LOG = process.env.SESSIONS_LOG
  || path.join(os.tmpdir(), `jeu-api-test-${process.pid}.log`);
process.env.SESSIONS_LOG = SESSIONS_LOG;

const { app, pool } = require('../server');

const suffix = `${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`;
const nicknameA = `api_a_${suffix}`;
const nicknameB = `api_b_${suffix}`;
const worldName = `Monde test ${suffix}`;
const scenes = [1, 2, 3].map((n) => `api_test_${suffix}_${n}`);
const PASSWORD = 'motdepasse123';

let server;
let baseUrl;
let playerA;
let playerB;
let duoId;
let worldId;

async function call(method, route, { key = API_KEY, body } = {}) {
  const headers = {};
  if (key !== null) headers['x-api-key'] = key;
  if (body !== undefined) headers['content-type'] = 'application/json';
  const res = await fetch(baseUrl + route, {
    method,
    headers,
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await res.text();
  let json;
  try {
    json = text ? JSON.parse(text) : null;
  } catch {
    json = text;
  }
  return { status: res.status, body: json };
}

before(async () => {
  try {
    const { rows } = await pool.query(
      `SELECT (SELECT count(*) FROM players)::int     AS players,
              (SELECT count(*) FROM worlds)::int      AS worlds,
              (SELECT count(*) FROM levels)::int      AS levels,
              (SELECT count(*) FROM completions)::int AS completions`
    );
    const counts = rows[0];
    if (counts.players || counts.worlds || counts.levels || counts.completions) {
      throw new Error(
        `base non vide (players=${counts.players}, worlds=${counts.worlds}, `
        + `levels=${counts.levels}, completions=${counts.completions})`
      );
    }
  } catch (err) {
    throw new Error(
      `Impossible de préparer les tests : ${err.message}. `
      + `Appliquez bdd/schema.sql sur une base vide et vérifiez DB_* `
      + `(DB_NAME=${process.env.DB_NAME}).`
    );
  }

  await new Promise((resolve, reject) => {
    server = app.listen(0, '127.0.0.1', resolve);
    server.on('error', reject);
  });
  baseUrl = `http://127.0.0.1:${server.address().port}`;
});

after(async () => {
  try {
    // Supprimer les joueurs efface en cascade leurs duos et leurs réussites.
    const ids = [playerA, playerB].filter(Boolean);
    if (ids.length > 0) {
      await pool.query('DELETE FROM players WHERE player_id = ANY($1::bigint[])', [ids]);
    }
    if (worldId) {
      await pool.query('DELETE FROM levels WHERE world_id = $1', [worldId]);
      await pool.query('DELETE FROM worlds WHERE world_id = $1', [worldId]);
    }
  } catch (err) {
    console.error('Nettoyage des tests :', err.message);
  }

  try {
    fs.rmSync(SESSIONS_LOG, { force: true });
  } catch {
    // rien à faire
  }

  if (server) await new Promise((resolve) => server.close(resolve));
  await pool.end();
});

test('services-api', async (t) => {
  await t.test('GET /health répond sans clé', async () => {
    const { status, body } = await call('GET', '/health', { key: null });
    assert.equal(status, 200);
    assert.deepEqual(body, { ok: true });
  });

  await t.test('les routes protégées refusent une clé absente ou fausse', async () => {
    assert.equal((await call('GET', '/leaderboard', { key: null })).status, 401);
    assert.equal((await call('GET', '/leaderboard', { key: 'mauvaise-cle' })).status, 401);
  });

  await t.test('POST /register valide le pseudo et le mot de passe', async () => {
    let r = await call('POST', '/register', { body: { nickname: 'ab', password: PASSWORD } });
    assert.equal(r.status, 400);
    assert.equal(r.body.error, 'invalid_nickname');

    r = await call('POST', '/register', { body: { nickname: `ok_${suffix}`, password: 'court' } });
    assert.equal(r.status, 400);
    assert.equal(r.body.error, 'invalid_password');

    r = await call('POST', '/register', { body: { nickname: nicknameA, password: PASSWORD } });
    assert.equal(r.status, 201);
    assert.equal(r.body.nickname, nicknameA);
    playerA = r.body.player_id;
    assert.ok(playerA);

    r = await call('POST', '/register', { body: { nickname: nicknameB, password: PASSWORD } });
    assert.equal(r.status, 201);
    playerB = r.body.player_id;
    assert.ok(playerB);
    assert.notEqual(playerA, playerB);
  });

  await t.test('POST /register refuse un pseudo déjà pris (casse ignorée)', async () => {
    const r = await call('POST', '/register', {
      body: { nickname: nicknameA.toUpperCase(), password: PASSWORD },
    });
    assert.equal(r.status, 409);
    assert.equal(r.body.error, 'nickname_taken');
  });

  await t.test('le mot de passe est stocké haché, jamais en clair', async () => {
    const { rows } = await pool.query(
      'SELECT password_hash FROM players WHERE player_id = $1',
      [playerA]
    );
    assert.match(rows[0].password_hash, /^\$2[aby]\$/);
    assert.notEqual(rows[0].password_hash, PASSWORD);
  });

  await t.test('POST /login refuse un inconnu, un mauvais mot de passe ou un corps vide', async () => {
    let r = await call('POST', '/login', {
      body: { nickname: `inconnu_${suffix}`, password: PASSWORD },
    });
    assert.equal(r.status, 401);
    assert.equal(r.body.error, 'invalid_credentials');

    r = await call('POST', '/login', { body: { nickname: nicknameA, password: 'mauvais-mot-de-passe' } });
    assert.equal(r.status, 401);

    r = await call('POST', '/login', { body: { nickname: nicknameA } });
    assert.equal(r.status, 400);
  });

  await t.test('POST /login accepte les bons identifiants (casse ignorée)', async () => {
    const r = await call('POST', '/login', {
      body: { nickname: nicknameA.toUpperCase(), password: PASSWORD },
    });
    assert.equal(r.status, 200);
    assert.equal(r.body.player_id, playerA);
    assert.equal(r.body.nickname, nicknameA);
  });

  await t.test('le monde et les niveaux de test sont créés', async () => {
    assert.ok(playerA && playerB, 'les deux joueurs doivent exister');
    const res = await pool.query(
      'INSERT INTO worlds (world_name, display_order) VALUES ($1, 1) RETURNING world_id',
      [worldName]
    );
    worldId = res.rows[0].world_id;
    assert.ok(worldId);

    for (let i = 0; i < scenes.length; i += 1) {
      await pool.query(
        `INSERT INTO levels (world_id, level_number, level_name, scene_code)
         VALUES ($1, $2, $3, $4)`,
        [worldId, i + 1, `Niveau ${i + 1}`, scenes[i]]
      );
    }
  });

  await t.test('GET /progress refuse une paire de joueurs invalide', async () => {
    const r = await call('GET', `/progress?player1_id=${playerA}&player2_id=${playerA}`);
    assert.equal(r.status, 400);
    assert.equal(r.body.error, 'invalid_players');
  });

  await t.test('GET /progress renvoie le duo et ses niveaux', async () => {
    const r = await call('GET', `/progress?player1_id=${playerA}&player2_id=${playerB}`);
    assert.equal(r.status, 200);
    duoId = r.body.duo_id;
    assert.ok(duoId);
    assert.equal(r.body.levels.length, scenes.length);
    assert.deepEqual(r.body.levels.map((l) => l.available), [true, false, false]);

    // L'ordre des deux joueurs ne change pas le duo.
    const reversed = await call('GET', `/progress?player1_id=${playerB}&player2_id=${playerA}`);
    assert.equal(reversed.status, 200);
    assert.equal(reversed.body.duo_id, duoId);
  });

  await t.test('POST /completions valide le corps et le niveau', async () => {
    let r = await call('POST', '/completions', {
      body: { player1_id: playerA, player2_id: playerB },
    });
    assert.equal(r.status, 400);
    assert.equal(r.body.error, 'invalid_body');

    r = await call('POST', '/completions', {
      body: {
        player1_id: playerA,
        player2_id: playerB,
        scene_code: 'scene_inconnue',
        time_ms: 1000,
      },
    });
    assert.equal(r.status, 404);
    assert.equal(r.body.error, 'level_not_found');
  });

  await t.test('POST /completions refuse un temps nul ou négatif', async () => {
    for (const timeMs of [0, -100]) {
      const r = await call('POST', '/completions', {
        body: {
          player1_id: playerA,
          player2_id: playerB,
          scene_code: scenes[0],
          time_ms: timeMs,
        },
      });
      assert.equal(r.status, 400);
      assert.equal(r.body.error, 'invalid_body');
    }
  });

  await t.test('un niveau verrouillé est refusé', async () => {
    const r = await call('POST', '/completions', {
      body: {
        player1_id: playerA,
        player2_id: playerB,
        scene_code: scenes[1],
        time_ms: 5000,
      },
    });
    assert.equal(r.status, 409);
    assert.equal(r.body.error, 'level_locked');
  });

  await t.test('réussir le premier niveau débloque le suivant', async () => {
    let r = await call('POST', '/completions', {
      body: {
        player1_id: playerA,
        player2_id: playerB,
        scene_code: scenes[0],
        time_ms: 12345,
        past_player_id: playerA,
      },
    });
    assert.equal(r.status, 201);
    assert.equal(r.body.duo_id, duoId);
    assert.equal(r.body.best_time_ms, 12345);
    assert.equal(r.body.max_reached_level, 1);

    // Un temps plus mauvais ne remplace pas le meilleur temps.
    r = await call('POST', '/completions', {
      body: {
        player1_id: playerA,
        player2_id: playerB,
        scene_code: scenes[0],
        time_ms: 20000,
      },
    });
    assert.equal(r.status, 201);
    assert.equal(r.body.best_time_ms, 12345);

    const progress = await call('GET', `/progress?player1_id=${playerA}&player2_id=${playerB}`);
    assert.equal(progress.status, 200);
    assert.equal(progress.body.duo_id, duoId);
    assert.equal(progress.body.max_reached_level, 1);
    assert.deepEqual(progress.body.levels.map((l) => l.available), [true, true, false]);
    assert.deepEqual(progress.body.levels.map((l) => l.reached), [true, false, false]);
    assert.equal(progress.body.levels[0].best_time_ms, 12345);
    assert.equal(progress.body.levels[0].completion_count, 2);
  });

  await t.test('GET /rankings renvoie le classement du niveau', async () => {
    const r = await call('GET', `/rankings?scene_code=${scenes[0]}`);
    assert.equal(r.status, 200);
    assert.equal(r.body.scene_code, scenes[0]);
    assert.equal(r.body.rankings.length, 1);
    const row = r.body.rankings[0];
    assert.equal(Number(row.ranking), 1);
    assert.equal(row.first_player_nickname, nicknameA);
    assert.equal(row.second_player_nickname, nicknameB);
    assert.equal(row.best_time_ms, 12345);
    assert.equal(Number(row.completion_count), 2);

    const invalid = await call('GET', '/rankings?scene_code=');
    assert.equal(invalid.status, 400);
    assert.equal(invalid.body.error, 'invalid_scene');
  });

  await t.test('GET /leaderboard classe le duo', async () => {
    const r = await call('GET', '/leaderboard');
    assert.equal(r.status, 200);
    assert.equal(r.body.leaderboard.length, 1);
    assert.equal(r.body.leaderboard[0].duo_id, duoId);
    assert.equal(r.body.leaderboard[0].completed_level_count, 1);
    assert.equal(r.body.leaderboard[0].total_level_count, scenes.length);
  });

  await t.test('réussir le deuxième niveau met à jour la progression', async () => {
    const r = await call('POST', '/completions', {
      body: {
        player1_id: playerA,
        player2_id: playerB,
        scene_code: scenes[1],
        time_ms: 8000,
      },
    });
    assert.equal(r.status, 201);
    assert.equal(r.body.max_reached_level, 2);

    const progress = await call('GET', `/progress?player1_id=${playerA}&player2_id=${playerB}`);
    assert.equal(progress.body.max_reached_level, 2);
    assert.deepEqual(progress.body.levels.map((l) => l.available), [true, true, true]);
  });

  await t.test('GET /history renvoie les réussites du duo', async () => {
    const r = await call('GET', `/history?player1_id=${playerA}&player2_id=${playerB}`);
    assert.equal(r.status, 200);
    assert.equal(r.body.duo_id, duoId);
    assert.equal(r.body.history.length, 3);
    assert.deepEqual(
      r.body.history.map((h) => h.time_ms).sort((a, b) => a - b),
      [8000, 12345, 20000]
    );
    const nicknames = new Set(
      r.body.history.flatMap((h) => [h.past_player_nickname, h.present_player_nickname])
    );
    assert.deepEqual(nicknames, new Set([nicknameA, nicknameB]));

    const invalid = await call('GET', `/history?player1_id=${playerA}`);
    assert.equal(invalid.status, 400);
    assert.equal(invalid.body.error, 'invalid_players');
  });

  await t.test('GET /leaderboard reflète les deux niveaux réussis', async () => {
    const r = await call('GET', '/leaderboard');
    assert.equal(r.body.leaderboard[0].completed_level_count, 2);
  });

  await t.test('POST /sessions valide et journalise une salle', async () => {
    let r = await call('POST', '/sessions', { body: { room_code: 'ABCD' } });
    assert.equal(r.status, 400);
    assert.equal(r.body.error, 'invalid_body');

    const started = new Date();
    const ended = new Date(started.getTime() + 60000);
    r = await call('POST', '/sessions', {
      body: {
        room_code: 'TST1',
        port: 7780,
        started_at: started.toISOString(),
        ended_at: ended.toISOString(),
        duration_s: 60,
        max_players: 2,
      },
    });
    assert.equal(r.status, 201);
    assert.equal(r.body.id, null);

    const list = await call('GET', '/sessions');
    assert.equal(list.status, 200);
    assert.ok(Array.isArray(list.body));
    assert.ok(list.body.some((s) => s.code_salle === 'TST1'));

    const stats = await call('GET', '/stats');
    assert.equal(stats.status, 200);
    assert.ok(stats.body.sessions >= 1);

    r = await call('POST', '/sessions', {
      body: {
        room_code: 'TST2',
        port: 7781,
        started_at: started.toISOString(),
        ended_at: ended.toISOString(),
        duration_s: -1,
        max_players: 2,
      },
    });
    assert.equal(r.status, 400);
  });
});
