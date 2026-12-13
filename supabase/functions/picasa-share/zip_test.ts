import { centralDirectory, crc32, dataDescriptor, dosDateTime, type Entry, localHeader } from "./zip.ts";

function assert(cond: boolean, msg: string) {
  if (!cond) throw new Error(msg);
}

Deno.test("crc32 matches known vector", () => {
  assert(crc32(new TextEncoder().encode("123456789")) === 0xcbf43926, "crc32 check value");
});

Deno.test("builds a structurally valid archive", () => {
  const enc = new TextEncoder();
  const [time, date] = dosDateTime(new Date("2024-05-06T07:08:10Z"));
  const files = [["Álbum/001 Grandma.jpg", enc.encode("jpeg-bytes")], ["Álbum/Stories.txt", enc.encode("story ✓")]] as const;
  const parts: Uint8Array[] = [];
  const entries: Entry[] = [];
  let offset = 0;
  for (const [n, data] of files) {
    const name = enc.encode(n);
    const h = localHeader(name, time, date);
    const crc = crc32(data);
    entries.push({ name, crc, size: data.length, offset });
    const d = dataDescriptor(crc, data.length);
    parts.push(h, data, d);
    offset += h.length + data.length + d.length;
  }
  const cd = centralDirectory(entries, offset, time, date);
  parts.push(cd);
  const total = parts.reduce((s, p) => s + p.length, 0);
  const zip = new Uint8Array(total);
  let p = 0;
  for (const part of parts) { zip.set(part, p); p += part.length; }
  const v = new DataView(zip.buffer);
  assert(v.getUint32(0, true) === 0x04034b50, "local header signature");
  const eocd = total - 22;
  assert(v.getUint32(eocd, true) === 0x06054b50, "end of central directory");
  assert(v.getUint16(eocd + 10, true) === 2, "entry count");
  assert(v.getUint32(eocd + 16, true) === offset, "central directory offset");
  assert(v.getUint32(offset, true) === 0x02014b50, "central header at offset");
});
