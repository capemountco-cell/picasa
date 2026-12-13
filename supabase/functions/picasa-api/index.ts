// picasa-api: AI backend for the Picasa iOS app (photo scanning & restoration).
//
// Keys never leave the server: OPENAI_API_KEY and REPLICATE_API_TOKEN are
// Supabase secrets. The app calls this function with the project's public anon
// key (verify_jwt) plus a random per-install device_id used for rate limiting.
//
// POST { action: "health" }
//      -> { ok, openai, replicate }
// POST { action: "process", device_id, tool, image_base64, options? }
//      tool = restore | restore_color          (OpenAI image edit, synchronous)
//           | colorize | descratch | enhance | upscale   (Replicate)
//      -> { status: "succeeded", image_base64 } | { status: "succeeded", output_url }
//       | { status: "processing", job_id }
// POST { action: "animate", device_id, image_base64, prompt? }
//      -> { status: "processing", job_id }
// POST { action: "status", device_id, job_id }
//      -> { status, output_url?, error? }
// POST { action: "describe", device_id, image_base64 }
//      -> { title, decade, story_prompt, people_count }
//
// Cloud library (anonymous account, secret kept in the iOS Keychain):
// POST { action: "register" } -> { account_id, secret }
// POST { action: "photo_upload", account_id, secret, photo_id, image_base64?, meta }
// POST { action: "photo_delete", account_id, secret, photo_id }
// POST { action: "album_upsert", account_id, secret, album_id, name, photo_ids }
// POST { action: "album_delete" | "album_share" | "album_unshare", account_id, secret, album_id }
//      album_share -> { share_code, url, zip_url }  (public zip via picasa-share)
// POST { action: "library", account_id, secret } -> { photos[], albums[] } (restore)

import { createClient } from "jsr:@supabase/supabase-js@2";

const OPENAI = Deno.env.get("OPENAI_API_KEY") ?? "";
const REPLICATE = Deno.env.get("REPLICATE_API_TOKEN") ?? "";
const BUCKET = "picasa-uploads";
const DEVICE_DAILY_LIMIT = 80;
const GLOBAL_DAILY_LIMIT = 2000;
const MAX_IMAGE_BYTES = 8_000_000;
const DEVICE = /^[A-Za-z0-9-]{16,64}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const REPLICATE_MODELS: Record<string, string[]> = {
  colorize: ["piddnad/ddcolor"],
  descratch: ["microsoft/bringing-old-photos-back-to-life"],
  enhance: ["sczhou/codeformer", "tencentarc/gfpgan"],
  upscale: ["nightmareai/real-esrgan"],
  animate: (Deno.env.get("PICASA_VIDEO_MODELS") ?? "bytedance/seedance-2.0-fast,wan-video/wan-2.2-i2v-fast,kwaivgi/kling-v2.1")
    .split(",").map((s) => s.trim()).filter(Boolean),
};
const OPENAI_IMAGE_MODELS = (Deno.env.get("PICASA_OPENAI_IMAGE_MODELS") ?? "gpt-image-2,gpt-image-1.5,gpt-image-1")
  .split(",").map((s) => s.trim()).filter(Boolean);
const OPENAI_TEXT_MODELS = ["gpt-5-mini", "gpt-4o-mini"];

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
}

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

function decodeImage(b64: unknown): Uint8Array | null {
  if (typeof b64 !== "string" || b64.length < 100) return null;
  try {
    const bytes = Uint8Array.from(atob(b64.replace(/^data:[^,]+,/, "")), (c) => c.charCodeAt(0));
    if (bytes.length > MAX_IMAGE_BYTES) return null;
    const jpeg = bytes[0] === 0xff && bytes[1] === 0xd8;
    const png = bytes[0] === 0x89 && bytes[1] === 0x50;
    return jpeg || png ? bytes : null;
  } catch {
    return null;
  }
}
function mime(bytes: Uint8Array) {
  return bytes[0] === 0x89 ? "image/png" : "image/jpeg";
}
function toBase64(bytes: Uint8Array): string {
  let s = "";
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) s += String.fromCharCode(...bytes.subarray(i, i + chunk));
  return btoa(s);
}

async function allow(device: string): Promise<boolean> {
  const { data, error } = await admin.rpc("picasa_bump_usage", { p_device: device, p_limit: DEVICE_DAILY_LIMIT, p_global: GLOBAL_DAILY_LIMIT });
  if (error) {
    console.error("usage", error.message);
    return true; // do not block users on a counter failure
  }
  return data === true;
}

// ---------------------------------------------------------------- OpenAI ----

const PROMPTS: Record<string, string> = {
  restore:
    "Restore this scanned old photograph. Remove scratches, dust, creases, tears, stains and film grain; fix fading and " +
    "exposure; gently sharpen faces and fine detail. Keep the exact same people, faces, expressions, poses, clothing, " +
    "composition, framing and era. Keep it black and white if it is black and white. Do not add or remove anything. " +
    "Photorealistic, natural, not airbrushed.",
  restore_color:
    "Restore and colorize this scanned old photograph. Remove scratches, dust, creases, tears, stains and grain; fix " +
    "fading and exposure; sharpen faces gently. Add natural, period-accurate colour with realistic skin tones. Keep the " +
    "exact same people, faces, expressions, poses, clothing, composition and framing. Do not add or remove anything. " +
    "Photorealistic, natural, not airbrushed.",
};

async function openAIEdit(tool: string, bytes: Uint8Array, extra: string): Promise<Uint8Array> {
  if (!OPENAI) throw new HttpError(503, "openai_not_configured");
  let lastError = "no_model";
  for (const model of OPENAI_IMAGE_MODELS) {
    for (const fidelity of [true, false]) {
      const form = new FormData();
      form.append("model", model);
      form.append("prompt", PROMPTS[tool] + (extra ? ` ${extra}` : ""));
      form.append("image", new Blob([bytes as BlobPart], { type: mime(bytes) }), mime(bytes) === "image/png" ? "photo.png" : "photo.jpg");
      form.append("size", "auto");
      form.append("quality", "high");
      if (fidelity) form.append("input_fidelity", "high");
      const r = await fetch("https://api.openai.com/v1/images/edits", {
        method: "POST",
        headers: { Authorization: `Bearer ${OPENAI}` },
        body: form,
      });
      const text = await r.text();
      if (r.ok) {
        const j = JSON.parse(text);
        const b64 = j.data?.[0]?.b64_json;
        if (b64) return Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
        const url = j.data?.[0]?.url;
        if (url) return new Uint8Array(await (await fetch(url)).arrayBuffer());
        throw new HttpError(502, "openai_empty");
      }
      lastError = `openai ${r.status}: ${text.slice(0, 300)}`;
      console.error(model, lastError);
      if (r.status === 400 && /input_fidelity/i.test(text) && fidelity) continue; // retry without it
      if (r.status === 400 && /safety|moderation/i.test(text)) throw new HttpError(422, "blocked_by_safety");
      if (r.status === 429 || r.status >= 500) throw new HttpError(503, "openai_busy");
      break; // try next model
    }
  }
  throw new HttpError(502, lastError);
}

async function openAIDescribe(bytes: Uint8Array) {
  if (!OPENAI) throw new HttpError(503, "openai_not_configured");
  const dataURL = `data:${mime(bytes)};base64,${toBase64(bytes)}`;
  const system =
    "You help families preserve old printed photos. Look at the photo and reply as JSON with keys: " +
    "title (max 6 words, warm, no names), decade (like \"1970s\" or \"unknown\"), " +
    "story_prompt (one gentle question, max 18 words, that invites the owner to tell the story behind it), " +
    "people_count (integer). Never guess anyone's identity.";
  let last = "";
  for (const model of OPENAI_TEXT_MODELS) {
    const r = await fetch("https://api.openai.com/v1/chat/completions", {
      method: "POST",
      headers: { Authorization: `Bearer ${OPENAI}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        model,
        response_format: { type: "json_object" },
        messages: [
          { role: "system", content: system },
          { role: "user", content: [{ type: "text", text: "Describe this photo." }, { type: "image_url", image_url: { url: dataURL } }] },
        ],
      }),
    });
    const text = await r.text();
    if (r.ok) {
      const j = JSON.parse(text);
      const out = JSON.parse(j.choices?.[0]?.message?.content ?? "{}");
      return {
        title: String(out.title ?? "").slice(0, 80),
        decade: String(out.decade ?? "unknown").slice(0, 20),
        story_prompt: String(out.story_prompt ?? "").slice(0, 200),
        people_count: Number.isFinite(out.people_count) ? Number(out.people_count) : 0,
      };
    }
    last = `openai ${r.status}: ${text.slice(0, 200)}`;
  }
  throw new HttpError(502, last);
}

// ------------------------------------------------------------- Replicate ----

type ModelInfo = { version: string; props: Record<string, any> };
const modelCache = new Map<string, ModelInfo>();

async function modelInfo(slug: string): Promise<ModelInfo | null> {
  const hit = modelCache.get(slug);
  if (hit) return hit;
  const r = await fetch(`https://api.replicate.com/v1/models/${slug}`, { headers: { Authorization: `Bearer ${REPLICATE}` } });
  if (!r.ok) {
    await r.body?.cancel();
    return null;
  }
  const j = await r.json();
  const version = j?.latest_version?.id;
  if (!version) return null;
  const props = j.latest_version?.openapi_schema?.components?.schemas?.Input?.properties ?? {};
  const info = { version, props };
  modelCache.set(slug, info);
  return info;
}

const IMAGE_KEYS = ["image", "input_image", "img", "start_image", "first_frame_image", "image_url"];

function enumOf(prop: any): string[] | null {
  if (Array.isArray(prop?.enum)) return prop.enum.map(String);
  for (const k of ["allOf", "anyOf", "oneOf"]) {
    if (Array.isArray(prop?.[k])) for (const p of prop[k]) if (Array.isArray(p?.enum)) return p.enum.map(String);
  }
  return null;
}

function buildInput(tool: string, props: Record<string, any>, imageURL: string, opts: Record<string, any>) {
  const input: Record<string, unknown> = {};
  const has = (k: string) => k in props;
  const key = IMAGE_KEYS.find(has);
  if (key) input[key] = imageURL;
  else if (has("reference_images")) input.reference_images = [imageURL];
  else input.image = imageURL;

  switch (tool) {
    case "colorize":
      if (has("model_size")) input.model_size = "large";
      break;
    case "descratch":
      if (has("with_scratch")) input.with_scratch = true;
      if (has("HR")) input.HR = false;
      break;
    case "enhance":
      if (has("codeformer_fidelity")) input.codeformer_fidelity = 0.7;
      if (has("background_enhance")) input.background_enhance = true;
      if (has("face_upsample")) input.face_upsample = true;
      if (has("upscale")) input.upscale = 2;
      if (has("scale")) input.scale = 2;
      break;
    case "upscale":
      if (has("scale")) input.scale = Math.min(4, Math.max(2, Number(opts.scale ?? 4)));
      if (has("face_enhance")) input.face_enhance = true;
      break;
    case "animate": {
      const prompt = typeof opts.prompt === "string" && opts.prompt.trim()
        ? opts.prompt.trim().slice(0, 400)
        : "Bring this old family photograph gently to life: the people blink, breathe and smile softly, subtle natural " +
          "head movement, hair and clothes move slightly, camera stays still. Keep faces, clothing and the photo's look " +
          "and colours exactly the same. No text.";
      if (has("prompt")) input.prompt = prompt;
      if (has("duration")) {
        const e = enumOf(props.duration);
        input.duration = e ? (e.includes("5") ? (typeof props.duration?.type === "string" && props.duration.type === "integer" ? 5 : "5") : e[0]) : 5;
      }
      if (has("resolution")) {
        const e = enumOf(props.resolution);
        input.resolution = e ? (e.find((x) => x === "720p") ?? e.find((x) => x === "480p") ?? e[0]) : "720p";
      }
      if (has("aspect_ratio")) {
        const e = enumOf(props.aspect_ratio);
        const want = String(opts.aspect ?? "3:4");
        input.aspect_ratio = e ? (e.includes(want) ? want : e.includes("adaptive") ? "adaptive" : e[0]) : want;
      }
      if (has("generate_audio")) input.generate_audio = false;
      if (has("camera_fixed")) input.camera_fixed = true;
      break;
    }
  }
  return input;
}

async function uploadForModel(device: string, bytes: Uint8Array): Promise<{ path: string; url: string }> {
  const ext = mime(bytes) === "image/png" ? "png" : "jpg";
  const path = `${device}/${crypto.randomUUID()}.${ext}`;
  const { error } = await admin.storage.from(BUCKET).upload(path, bytes, { contentType: mime(bytes), upsert: false });
  if (error) throw new HttpError(500, `upload_failed: ${error.message}`);
  const { data, error: signErr } = await admin.storage.from(BUCKET).createSignedUrl(path, 3 * 3600);
  if (signErr || !data) throw new HttpError(500, "sign_failed");
  return { path, url: data.signedUrl };
}

function firstOutput(output: unknown): string | null {
  if (typeof output === "string") return output;
  if (Array.isArray(output)) {
    const s = output.filter((x) => typeof x === "string") as string[];
    return s[s.length - 1] ?? null; // some models return [input, output]
  }
  if (output && typeof output === "object") {
    for (const v of Object.values(output as Record<string, unknown>)) if (typeof v === "string" && v.startsWith("http")) return v;
  }
  return null;
}

async function startReplicate(device: string, tool: string, bytes: Uint8Array, opts: Record<string, any>, wait: boolean) {
  if (!REPLICATE) throw new HttpError(503, "replicate_not_configured");
  const upload = await uploadForModel(device, bytes);
  let lastError = "no_model_available";
  for (const slug of REPLICATE_MODELS[tool] ?? []) {
    const info = await modelInfo(slug);
    if (!info) {
      lastError = `model_unavailable: ${slug}`;
      continue;
    }
    const input = buildInput(tool, info.props, upload.url, opts);
    const r = await fetch("https://api.replicate.com/v1/predictions", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${REPLICATE}`,
        "Content-Type": "application/json",
        ...(wait ? { Prefer: "wait=55" } : {}),
      },
      body: JSON.stringify({ version: info.version, input }),
    });
    const text = await r.text();
    if (!r.ok) {
      lastError = `replicate ${r.status}: ${text.slice(0, 300)}`;
      console.error(slug, lastError);
      if (r.status === 402) throw new HttpError(503, "replicate_out_of_credit");
      continue;
    }
    const p = JSON.parse(text);
    const { data: job, error } = await admin.from("picasa_jobs").insert({
      device_id: device, tool, prediction_id: p.id, upload_path: upload.path, status: p.status ?? "starting",
    }).select("id").single();
    if (error || !job) throw new HttpError(500, "job_insert_failed");
    if (p.status === "succeeded") {
      const url = firstOutput(p.output);
      await finish(job.id, upload.path, url ? "succeeded" : "failed", url, url ? null : "no_output");
      return url ? { status: "succeeded", output_url: url, job_id: job.id } : { status: "failed", error: "no_output" };
    }
    if (p.status === "failed" || p.status === "canceled") {
      await finish(job.id, upload.path, "failed", null, String(p.error ?? p.status));
      lastError = String(p.error ?? p.status);
      continue;
    }
    return { status: "processing", job_id: job.id };
  }
  await admin.storage.from(BUCKET).remove([upload.path]);
  throw new HttpError(502, lastError);
}

async function finish(jobId: string, uploadPath: string | null, status: string, url: string | null, error: string | null) {
  await admin.from("picasa_jobs").update({ status, output_url: url, error, updated_at: new Date().toISOString() }).eq("id", jobId);
  if (uploadPath) await admin.storage.from(BUCKET).remove([uploadPath]);
}

async function jobStatus(device: string, jobId: string) {
  const { data: job, error } = await admin.from("picasa_jobs").select("*").eq("id", jobId).eq("device_id", device).maybeSingle();
  if (error || !job) throw new HttpError(404, "job_not_found");
  if (job.status === "succeeded" || job.status === "failed") {
    return { status: job.status, output_url: job.output_url, error: job.error };
  }
  const r = await fetch(`https://api.replicate.com/v1/predictions/${job.prediction_id}`, { headers: { Authorization: `Bearer ${REPLICATE}` } });
  if (!r.ok) {
    await r.body?.cancel();
    return { status: "processing" };
  }
  const p = await r.json();
  if (p.status === "succeeded") {
    const url = firstOutput(p.output);
    await finish(job.id, job.upload_path, url ? "succeeded" : "failed", url, url ? null : "no_output");
    return url ? { status: "succeeded", output_url: url } : { status: "failed", error: "no_output" };
  }
  if (p.status === "failed" || p.status === "canceled") {
    const err = String(p.error ?? p.status).slice(0, 400);
    await finish(job.id, job.upload_path, "failed", null, err);
    return { status: "failed", error: err };
  }
  return { status: "processing" };
}

// ----------------------------------------------------------------- cloud ----
// Anonymous library accounts: the app registers once and keeps account_id +
// secret in the Keychain. The secret doubles as the recovery code.

const LIB_BUCKET = "picasa-library";
const MAX_PHOTOS_PER_ACCOUNT = 20_000;
const SHARE_BASE = `${Deno.env.get("SUPABASE_URL")}/functions/v1/picasa-share`;

async function sha256(s: string): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}
function randomCode(len: number): string {
  const alphabet = "abcdefghjkmnpqrstuvwxyz23456789";
  const bytes = crypto.getRandomValues(new Uint8Array(len));
  return [...bytes].map((b) => alphabet[b % alphabet.length]).join("");
}
function str(v: unknown, max: number): string {
  return typeof v === "string" ? v.slice(0, max) : "";
}

async function authAccount(body: Record<string, any>): Promise<string> {
  const id = String(body.account_id ?? "");
  const secret = String(body.secret ?? "");
  if (!UUID.test(id) || secret.length < 20) throw new HttpError(401, "bad_account");
  const { data } = await admin.from("picasa_accounts").select("id,secret_hash").eq("id", id).maybeSingle();
  if (!data || data.secret_hash !== (await sha256(secret))) throw new HttpError(401, "bad_account");
  await admin.from("picasa_accounts").update({ last_seen_at: new Date().toISOString() }).eq("id", id);
  return id;
}

async function cloud(action: string, body: Record<string, any>): Promise<Response | null> {
  if (action === "register") {
    const secret = randomCode(28);
    const { data, error } = await admin.from("picasa_accounts").insert({ secret_hash: await sha256(secret) }).select("id").single();
    if (error || !data) throw new HttpError(500, "register_failed");
    return json({ account_id: data.id, secret });
  }
  if (!action.startsWith("photo_") && !action.startsWith("album_") && action !== "library") return null;
  const account = await authAccount(body);

  if (action === "photo_upload") {
    const id = String(body.photo_id ?? "");
    if (!UUID.test(id)) return json({ error: "bad_photo_id" }, 400);
    const { data: existing } = await admin.from("picasa_photos").select("account_id").eq("id", id).maybeSingle();
    if (existing && existing.account_id !== account) return json({ error: "forbidden" }, 403);
    const meta = body.meta ?? {};
    const row: Record<string, unknown> = {
      id, account_id: account,
      title: str(meta.title, 200), story: str(meta.story, 5000), date_text: str(meta.date_text, 100),
      place: str(meta.place, 200), is_favorite: meta.is_favorite === true,
      people: Array.isArray(meta.people) ? meta.people.slice(0, 50).map((p: unknown) => str(p, 100)) : [],
      updated_at: new Date().toISOString(),
    };
    if (typeof meta.created_at === "string" && !isNaN(Date.parse(meta.created_at))) row.created_at = meta.created_at;
    if (body.image_base64) {
      const bytes = decodeImage(body.image_base64);
      if (!bytes) return json({ error: "bad_image" }, 400);
      if (!existing) {
        const { count } = await admin.from("picasa_photos").select("id", { count: "exact", head: true }).eq("account_id", account);
        if ((count ?? 0) >= MAX_PHOTOS_PER_ACCOUNT) return json({ error: "library_full" }, 413);
      }
      const path = `${account}/${id}.${mime(bytes) === "image/png" ? "png" : "jpg"}`;
      const { error } = await admin.storage.from(LIB_BUCKET).upload(path, bytes, { contentType: mime(bytes), upsert: true });
      if (error) throw new HttpError(500, `upload_failed: ${error.message}`);
      row.path = path;
      row.bytes = bytes.length;
    } else if (!existing) {
      return json({ error: "image_required" }, 400);
    }
    const { error } = await admin.from("picasa_photos").upsert(row);
    if (error) throw new HttpError(500, `save_failed: ${error.message}`);
    return json({ ok: true });
  }

  if (action === "photo_delete") {
    const id = String(body.photo_id ?? "");
    const { data } = await admin.from("picasa_photos").select("path").eq("id", id).eq("account_id", account).maybeSingle();
    if (data) {
      await admin.storage.from(LIB_BUCKET).remove([data.path]);
      await admin.from("picasa_photos").delete().eq("id", id);
    }
    return json({ ok: true });
  }

  if (action === "album_upsert") {
    const id = String(body.album_id ?? "");
    if (!UUID.test(id)) return json({ error: "bad_album_id" }, 400);
    const { data: existing } = await admin.from("picasa_albums").select("account_id").eq("id", id).maybeSingle();
    if (existing && existing.account_id !== account) return json({ error: "forbidden" }, 403);
    const ids = (Array.isArray(body.photo_ids) ? body.photo_ids : []).map(String).filter((x: string) => UUID.test(x)).slice(0, 5000);
    const { error } = await admin.from("picasa_albums").upsert({
      id, account_id: account, name: str(body.name, 120) || "Album", photo_ids: ids, updated_at: new Date().toISOString(),
    });
    if (error) throw new HttpError(500, `save_failed: ${error.message}`);
    return json({ ok: true });
  }

  if (action === "album_delete") {
    await admin.from("picasa_albums").delete().eq("id", String(body.album_id ?? "")).eq("account_id", account);
    return json({ ok: true });
  }

  if (action === "album_share" || action === "album_unshare") {
    const id = String(body.album_id ?? "");
    const { data } = await admin.from("picasa_albums").select("share_code").eq("id", id).eq("account_id", account).maybeSingle();
    if (!data) return json({ error: "album_not_synced" }, 404);
    if (action === "album_unshare") {
      await admin.from("picasa_albums").update({ share_code: null, shared_at: null }).eq("id", id);
      return json({ ok: true });
    }
    const code = data.share_code ?? randomCode(12);
    if (!data.share_code) await admin.from("picasa_albums").update({ share_code: code, shared_at: new Date().toISOString() }).eq("id", id);
    return json({ share_code: code, url: `${SHARE_BASE}/${code}`, zip_url: `${SHARE_BASE}/${code}.zip` });
  }

  if (action === "library") {
    const { data: photos } = await admin.from("picasa_photos").select("*").eq("account_id", account).order("created_at");
    const { data: albums } = await admin.from("picasa_albums").select("id,name,photo_ids,share_code").eq("account_id", account);
    const out = [];
    for (const p of photos ?? []) {
      const { data } = await admin.storage.from(LIB_BUCKET).createSignedUrl(p.path, 6 * 3600);
      out.push({ ...p, url: data?.signedUrl ?? null });
    }
    return json({
      photos: out,
      albums: (albums ?? []).map((a) => ({ ...a, share_url: a.share_code ? `${SHARE_BASE}/${a.share_code}` : null })),
    });
  }
  return json({ error: "unknown_action" }, 400);
}

// ----------------------------------------------------------------- serve ----

class HttpError extends Error {
  constructor(public status: number, message: string) {
    super(message);
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  let body: Record<string, any>;
  try {
    body = await req.json();
  } catch {
    return json({ error: "bad_json" }, 400);
  }
  const action = String(body.action ?? "");
  try {
    if (action === "health") return json({ ok: true, openai: !!OPENAI, replicate: !!REPLICATE, service: "picasa-api", version: 1 });

    const cloudResponse = await cloud(action, body);
    if (cloudResponse) return cloudResponse;

    const device = String(body.device_id ?? "");
    if (!DEVICE.test(device)) return json({ error: "bad_device_id" }, 400);

    if (action === "status") {
      const id = String(body.job_id ?? "");
      if (!UUID.test(id)) return json({ error: "bad_job_id" }, 400);
      return json(await jobStatus(device, id));
    }

    const bytes = decodeImage(body.image_base64);
    if (!bytes) return json({ error: "bad_image", detail: "JPEG or PNG under 8 MB expected" }, 400);
    if (!(await allow(device))) return json({ error: "daily_limit" }, 429);
    const opts = (body.options && typeof body.options === "object") ? body.options : {};

    if (action === "describe") return json(await openAIDescribe(bytes));

    if (action === "animate") {
      return json(await startReplicate(device, "animate", bytes, { ...opts, prompt: body.prompt }, false));
    }

    if (action === "process") {
      const tool = String(body.tool ?? "");
      if (tool === "restore" || tool === "restore_color") {
        const extra = typeof opts.note === "string" ? opts.note.slice(0, 200) : "";
        const out = await openAIEdit(tool, bytes, extra);
        return json({ status: "succeeded", image_base64: toBase64(out) });
      }
      if (["colorize", "descratch", "enhance", "upscale"].includes(tool)) {
        return json(await startReplicate(device, tool, bytes, opts, true));
      }
      return json({ error: "unknown_tool" }, 400);
    }
    return json({ error: "unknown_action" }, 400);
  } catch (e) {
    if (e instanceof HttpError) return json({ error: e.message }, e.status);
    console.error(e);
    return json({ error: "server_error", detail: String(e).slice(0, 300) }, 500);
  }
});
