import { createClient } from "@supabase/supabase-js";

// Roadmap AP-4.1 – subtitles from OpenSubtitles for titles whose stream has none. The API key (and
// optionally a free account for 20 instead of 5 downloads a day) stays here as a secret; a subtitle
// fetched once is kept in a table, so the same episode costs the quota only once for everybody.
// In: {v:1, lang:"de", tmdb?, kind:"movie"|"episode", query, year?, season?, episode?}
// Out: {vtt, lang, name} or {error}.
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
const API = "https://api.opensubtitles.com/api/v1";
const UA = "Couchpotato v1.0";
const TABLE = "couchpotato_subtitles";
let token: { value: string; base: string; at: number } | null = null;

async function os(path: string, init: RequestInit = {}, base = API) {
  const key = Deno.env.get("OPENSUBTITLES_API_KEY") ?? "";
  const headers: Record<string, string> = { "Api-Key": key, "User-Agent": UA, "Accept": "application/json", ...(init.headers as Record<string, string> ?? {}) };
  if (init.body) headers["Content-Type"] = "application/json";
  if (token && path !== "/login") headers["Authorization"] = `Bearer ${token.value}`;
  const r = await fetch(base + path, { ...init, headers });
  const text = await r.text();
  let body: any = null;
  try { body = JSON.parse(text); } catch { body = { message: text.slice(0, 200) }; }
  return { status: r.status, body };
}

/** With a free account: log in once (token kept ~12 h in this worker). */
async function login() {
  const user = Deno.env.get("OPENSUBTITLES_USER"), pass = Deno.env.get("OPENSUBTITLES_PASSWORD");
  if (!user || !pass || (token && Date.now() - token.at < 12 * 3600_000)) return;
  const r = await os("/login", { method: "POST", body: JSON.stringify({ username: user, password: pass }) });
  if (r.status === 200 && r.body?.token) token = { value: r.body.token, base: r.body.base_url ? `https://${r.body.base_url}/api/v1` : API, at: Date.now() };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "POST required" }, 405);
  try {
    const b = await req.json();
    if (b.v !== 1) return json({ error: "Bitte Couchpotato aktualisieren" }, 426);
    const lang = /^[a-z]{2}(-[a-z]{2})?$/i.test(String(b.lang ?? "")) ? String(b.lang).toLowerCase() : "de";
    const kind = b.kind === "episode" ? "episode" : "movie";
    const tmdb = Number.isSafeInteger(Number(b.tmdb)) && Number(b.tmdb) > 0 ? Number(b.tmdb) : null;
    const query = String(b.query ?? "").trim().slice(0, 120);
    const year = /^\d{4}$/.test(String(b.year ?? "")) ? String(b.year) : null;
    const season = Number.isInteger(Number(b.season)) ? Number(b.season) : null;
    const episode = Number.isInteger(Number(b.episode)) ? Number(b.episode) : null;
    if (!tmdb && !query) return json({ error: "Titel fehlt" }, 400);
    if (kind === "episode" && (season == null || episode == null)) return json({ error: "Staffel/Folge fehlt" }, 400);
    const cacheKey = [kind, tmdb ? `t${tmdb}` : `q${query.toLowerCase()}${year ?? ""}`, season ?? "", episode ?? "", lang].join(":");

    const url = Deno.env.get("SUPABASE_URL");
    const secrets = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    const db = url && secrets.default ? createClient(url, secrets.default, { auth: { persistSession: false } }) : null;
    if (db) {
      const { data } = await db.from(TABLE).select("vtt, name, created_at").eq("key", cacheKey).maybeSingle();
      if (data?.vtt) return json({ vtt: data.vtt, lang, name: data.name, cached: true });
      // "nothing found" is asked again after a week
      if (data && !data.vtt && Date.now() - Date.parse(data.created_at) < 7 * 86400_000) return json({ error: "Keine Untertitel gefunden" }, 404);
    }
    if (!Deno.env.get("OPENSUBTITLES_API_KEY")) return json({ error: "Untertitel-Suche nicht eingerichtet" }, 503);

    // search
    const p = new URLSearchParams({ languages: lang });
    if (kind === "episode") {
      if (tmdb) p.set("parent_tmdb_id", String(tmdb)); else p.set("query", query);
      p.set("season_number", String(season)); p.set("episode_number", String(episode));
    } else {
      if (tmdb) p.set("tmdb_id", String(tmdb)); else { p.set("query", query); if (year) p.set("year", year); }
    }
    const s = await os(`/subtitles?${p}`);
    if (s.status !== 200) return json({ error: `OpenSubtitles: ${s.body?.message ?? s.status}` }, 502);
    const items = (s.body?.data ?? []) as any[];
    const best = items
      .filter((x) => x?.attributes?.files?.[0]?.file_id && !x.attributes.ai_translated)
      .sort((a, z) => Number(!!a.attributes.hearing_impaired) - Number(!!z.attributes.hearing_impaired) ||
        Number(!!z.attributes.from_trusted) - Number(!!a.attributes.from_trusted) ||
        (z.attributes.download_count ?? 0) - (a.attributes.download_count ?? 0))[0];
    if (!best) {
      if (db) await db.from(TABLE).upsert({ key: cacheKey, vtt: null, name: null, created_at: new Date().toISOString() });
      return json({ error: "Keine Untertitel gefunden" }, 404);
    }

    // download (counts against the daily quota)
    await login();
    const d = await os("/download", { method: "POST", body: JSON.stringify({ file_id: best.attributes.files[0].file_id, sub_format: "webvtt" }) }, token?.base ?? API);
    if (d.status === 406 || d.status === 429) return json({ error: "Heute keine Untertitel-Downloads mehr übrig" }, 429);
    if (d.status !== 200 || !d.body?.link) return json({ error: `OpenSubtitles: ${d.body?.message ?? d.status}` }, 502);
    const file = await fetch(d.body.link);
    let vtt = await file.text();
    if (!vtt.startsWith("WEBVTT")) vtt = "WEBVTT\n\n" + vtt;
    if (vtt.length > 1_500_000) return json({ error: "Untertitel zu groß" }, 413);
    const name = String(best.attributes.release ?? best.attributes.files[0].file_name ?? "").slice(0, 200);
    if (db) await db.from(TABLE).upsert({ key: cacheKey, vtt, name });
    return json({ vtt, lang, name });
  } catch (e) {
    return json({ error: e instanceof Error ? e.message : String(e) }, 500);
  }
});
