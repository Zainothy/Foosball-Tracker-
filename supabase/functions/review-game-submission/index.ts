import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { CONFIG, computePlacements, replayGames } from "../_shared/leagueEngine.mjs";

function cors(origin: string | null) {
  return { "Access-Control-Allow-Origin": origin ?? "*", "Access-Control-Allow-Headers": "authorization, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS" };
}

Deno.serve(async (req) => {
  const origin = req.headers.get("origin");
  if (req.method === "OPTIONS") return new Response(null, { headers: cors(origin) });
  const headers = { ...cors(origin), "Content-Type": "application/json" };
  const respond = (status: number, body: Record<string, unknown>) => new Response(JSON.stringify(body), { status, headers });
  try {
    const url = Deno.env.get("SUPABASE_URL")!;
    const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
    const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const authorization = req.headers.get("Authorization") ?? "";
    const userClient = createClient(url, anon, { global: { headers: { Authorization: authorization } } });
    const { data: { user } } = await userClient.auth.getUser();
    if (!user) return respond(401, { error: "Not authenticated" });
    const { submission_id, status } = await req.json();
    if (!submission_id || !["approved", "rejected"].includes(status)) return respond(400, { error: "Invalid review" });
    if (status === "rejected") {
      const { data, error } = await userClient.rpc("review_game_submission", { p_submission_id: submission_id, p_status: status });
      return error ? respond(403, { error: error.message }) : respond(200, { submission: data });
    }
    const { data: allowed, error: capabilityError } = await userClient.rpc("has_capability", { p_capability: "games:approve_match" });
    if (capabilityError || !allowed) return respond(403, { error: "Game approval permission required" });
    const admin = createClient(url, service);
    const [{ data: submission, error: submissionError }, { data: stateRow, error: stateError }] = await Promise.all([
      admin.from("game_submissions").select("*").eq("id", submission_id).eq("status", "pending").maybeSingle(),
      admin.from("app_state").select("state").eq("id", 1).single(),
    ]);
    if (submissionError || !submission) return respond(404, { error: submissionError?.message || "Pending submission not found" });
    if (stateError || !stateRow?.state) return respond(500, { error: stateError?.message || "League state not found" });
    const state = stateRow.state;
    const payload = submission.payload || {};
    const scoreA = Number(payload.scoreA), scoreB = Number(payload.scoreB);
    const players = state.players || [], games = state.games || [], seasons = state.seasons || [];
    if (!Array.isArray(payload.sideA) || !Array.isArray(payload.sideB) || payload.sideA.length !== 2 || payload.sideB.length !== 2 || new Set([...payload.sideA, ...payload.sideB]).size !== 4 || !Number.isInteger(scoreA) || !Number.isInteger(scoreB) || scoreA < 0 || scoreB < 0 || scoreA === scoreB || !payload.id) return respond(400, { error: "Submission has invalid players or score" });
    if ([...payload.sideA, ...payload.sideB].some((id: string) => !players.some((player: {id: string}) => player.id === id))) return respond(409, { error: "A submitted player is no longer on the roster" });
    const gameDate = submission.played_at || payload.date;
    if (!gameDate || Number.isNaN(new Date(gameDate).getTime())) return respond(400, { error: "Submission has an invalid played time" });
    const teamSet = new Set([...payload.sideA, ...payload.sideB]);
    for (const [playerId, penalty] of Object.entries(payload.penalties || {}) as [string, { yellow?: number; red?: number; reason?: string }][]) {
      const yellow = penalty.yellow || 0, red = penalty.red || 0;
      if (!teamSet.has(playerId) || !Number.isInteger(yellow) || !Number.isInteger(red) || yellow < 0 || red < 0 || ((yellow + red) > 0 && !(typeof penalty.reason === "string" && penalty.reason.trim()))) return respond(400, { error: "Disciplinary cards need a valid player and a reason" });
    }
    const duplicate = games.some((game: {date: string;sideA: string[];sideB: string[];scoreA: number;scoreB: number}) => game.date?.slice(0, 10) === gameDate.slice(0, 10) && game.scoreA === scoreA && game.scoreB === scoreB && game.sideA.length + game.sideB.length === teamSet.size && [...game.sideA, ...game.sideB].every((id) => teamSet.has(id)));
    if (duplicate) return respond(409, { error: "A game with the same players and score is already in official history" });

    const approvedGame = { ...payload, id: payload.id, sideA: payload.sideA, sideB: payload.sideB, scoreA, scoreB, winner: scoreA > scoreB ? "A" : "B", date: gameDate };
    const basePlayers = players.map((player: Record<string, unknown>) => ({ ...player, mmr: CONFIG.STARTING_MMR, pts: CONFIG.STARTING_PTS, mmr_atk: CONFIG.STARTING_MMR, mmr_def: CONFIG.STARTING_MMR, wins: 0, losses: 0, streak: 0, streakPower: 0, lossStreakPower: 0, wins_atk: 0, losses_atk: 0, wins_def: 0, losses_def: 0 }));
    const allGames = [...games, approvedGame];
    const replay = replayGames(basePlayers, allGames, state.seasonStart, seasons);
    const mergedPlayers = replay.players.map((player: Record<string, unknown>) => {
      const original = players.find((item: Record<string, unknown>) => item.id === player.id);
      return original ? { ...player, name: original.name, championships: original.championships || [], runnerUps: original.runnerUps || [], thirdPlaces: original.thirdPlaces || [], position: original.position || [], preferredRole: original.preferredRole || "FLEX" } : player;
    });
    const expectedVersion = Number(state._v || 0);
    const nextState = { ...state, players: mergedPlayers, games: replay.games, monthlyPlacements: computePlacements(replay.games, seasons), _v: expectedVersion + 1, _meta: { ...(state._meta || {}), lastWriteAt: new Date().toISOString(), lastWriterId: `review:${user.id}` } };
    const { data: committed, error: commitError } = await admin.rpc("publish_reviewed_game", { p_actor_user_id: user.id, p_submission_id: submission.id, p_expected_v: expectedVersion, p_new_state: nextState });
    if (commitError) return respond(409, { error: commitError.message });
    if (!committed) return respond(409, { error: "League state changed during review; reload and try again" });
    return respond(200, { ok: true, game_id: approvedGame.id, version: expectedVersion + 1 });
  } catch (error) { return respond(500, { error: error instanceof Error ? error.message : "Game review failed" }); }
});
