// picasa-share: public, one-tap download of a shared Picasa album.
//
//   GET /picasa-share/<code>        -> the whole album as a .zip (attachment)
//   GET /picasa-share/<code>.zip    -> same
//   GET /picasa-share/<code>.json   -> { name, photos: [{ id, title, story, date_text, place, people, url }] }
//
// Only albums whose owner tapped "Share" in the app have a share_code. The zip
// is streamed one photo at a time (STORE method + data descriptors), so large
// albums never sit in memory. verify_jwt is off: the link is the credential.

import { createClient } from "jsr:@supabase/supabase-js@2";
import { centralDirectory, crc32, dataDescriptor, dosDateTime, type Entry, localHeader } from "./zip.ts";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const LIB_BUCKET = "picasa-library";
const CODE = /^[a-z0-9]{8,32}$/;

const cors = { "Access-Control-Allow-Origin": "*" };


function safeName(s: string): string {
  return s.replace(/[\\/:*?"<>|\u0000-\u001f]/g, "").replace(/\s+/g, " ").trim().slice(0, 60);
}

type Photo = { id: string; path: string; title: string; story: string; date_text: string; place: string; people: string[] };

async function loadAlbum(code: string): Promise<{ name: string; photos: Photo[] } | null> {
  const { data: album } = await admin.from("picasa_albums").select("name,photo_ids,account_id").eq("share_code", code).maybeSingle();
  if (!album) return null;
  const ids: string[] = album.photo_ids ?? [];
  if (ids.length === 0) return { name: album.name, photos: [] };
  const { data: rows } = await admin.from("picasa_photos").select("id,path,title,story,date_text,place,people")
    .eq("account_id", album.account_id).in("id", ids);
  const byId = new Map((rows ?? []).map((r: Photo) => [r.id, r]));
  return { name: album.name, photos: ids.map((id) => byId.get(id)).filter((p): p is Photo => !!p) };
}

function zipStream(albumName: string, photos: Photo[]): ReadableStream<Uint8Array> {
  const enc = new TextEncoder();
  const [time, date] = dosDateTime(new Date());
  const entries: Entry[] = [];
  const used = new Set<string>();
  let offset = 0;
  let i = 0;
  let notesDone = false;

  const fileName = (p: Photo, n: number) => {
    const ext = p.path.endsWith(".png") ? "png" : "jpg";
    const base = `${String(n).padStart(3, "0")}${p.title ? " " + safeName(p.title) : ""}`;
    let name = `${base}.${ext}`;
    let k = 2;
    while (used.has(name)) name = `${base} (${k++}).${ext}`;
    used.add(name);
    return `${safeName(albumName) || "Album"}/${name}`;
  };

  const storiesText = () => {
    const lines = [`${albumName}`, `${photos.length} photos, shared from Picasa`, ""];
    photos.forEach((p, n) => {
      const bits = [p.title, p.date_text, p.place].filter(Boolean).join(" · ");
      lines.push(`${String(n + 1).padStart(3, "0")} ${bits}`);
      if (p.people?.length) lines.push(`    People: ${p.people.join(", ")}`);
      if (p.story) lines.push(`    ${p.story.replace(/\n/g, "\n    ")}`);
    });
    return enc.encode(lines.join("\n") + "\n");
  };

  return new ReadableStream<Uint8Array>({
    async pull(controller) {
      const emit = (name: string, data: Uint8Array) => {
        const nameBytes = enc.encode(name);
        const header = localHeader(nameBytes, time, date);
        const crc = crc32(data);
        entries.push({ name: nameBytes, crc, size: data.length, offset });
        controller.enqueue(header);
        controller.enqueue(data);
        const dd = dataDescriptor(crc, data.length);
        controller.enqueue(dd);
        offset += header.length + data.length + dd.length;
      };
      while (i < photos.length) {
        const p = photos[i++];
        const { data } = await admin.storage.from(LIB_BUCKET).download(p.path);
        if (!data) continue; // skip a missing file rather than fail the whole album
        emit(fileName(p, i), new Uint8Array(await data.arrayBuffer()));
        return;
      }
      if (!notesDone) {
        notesDone = true;
        if (photos.some((p) => p.story || p.title || p.people?.length)) {
          emit(`${safeName(albumName) || "Album"}/Stories.txt`, storiesText());
          return;
        }
      }
      controller.enqueue(centralDirectory(entries, offset, time, date));
      controller.close();
    },
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "GET" && req.method !== "HEAD") return new Response("method not allowed", { status: 405 });
  const url = new URL(req.url);
  const last = url.pathname.split("/").filter(Boolean).pop() ?? "";
  const m = last.match(/^([a-z0-9]+)(\.zip|\.json)?$/);
  if (!m || !CODE.test(m[1])) return new Response("Album not found", { status: 404, headers: cors });
  const album = await loadAlbum(m[1]);
  if (!album) return new Response("This album is no longer shared.", { status: 404, headers: cors });

  if (m[2] === ".json") {
    const photos = [];
    for (const p of album.photos) {
      const { data } = await admin.storage.from(LIB_BUCKET).createSignedUrl(p.path, 6 * 3600);
      photos.push({ id: p.id, title: p.title, story: p.story, date_text: p.date_text, place: p.place, people: p.people, url: data?.signedUrl ?? null });
    }
    return new Response(JSON.stringify({ name: album.name, photos }), { headers: { ...cors, "Content-Type": "application/json" } });
  }

  const fname = (safeName(album.name) || "Album") + ".zip";
  const headers = {
    ...cors,
    "Content-Type": "application/zip",
    "Content-Disposition": `attachment; filename="${fname.replace(/[^\x20-\x7e]/g, "_")}"; filename*=UTF-8''${encodeURIComponent(fname)}`,
    "Cache-Control": "no-store",
  };
  if (req.method === "HEAD") return new Response(null, { headers });
  return new Response(zipStream(album.name, album.photos), { headers });
});
