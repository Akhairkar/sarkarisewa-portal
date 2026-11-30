// Publishes exactly ONE queued page per run (one "page" may be several files).
// Queue: publish-queue/queue.json = [{ "name": "...", "paths": ["repo/path", ...] }, ...]
// Each path must be staged at publish-queue/files/<same repo path>.
// Safety: never overwrites an existing file, and stops before changing anything
// if any file of the next entry is missing or already exists.
import fs from "node:fs";
import path from "node:path";

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const QUEUE = path.join(ROOT, "publish-queue", "queue.json");
const STAGE = path.join(ROOT, "publish-queue", "files");

const queue = JSON.parse(fs.readFileSync(QUEUE, "utf8"));
if (!Array.isArray(queue) || queue.length === 0) {
  console.log("[publish-next] queue is empty; nothing to publish");
  process.exit(0);
}
const entry = queue[0];
const paths = entry.paths;
if (!entry.name || !Array.isArray(paths) || paths.length === 0) {
  console.error("[publish-next] first queue entry is invalid"); process.exit(1);
}
for (const p of paths) {
  if (path.isAbsolute(p) || p.split("/").includes("..")) { console.error(`[publish-next] unsafe path: ${p}`); process.exit(1); }
  if (!fs.existsSync(path.join(STAGE, p))) { console.error(`[publish-next] missing staged file: ${p}`); process.exit(1); }
  if (fs.existsSync(path.join(ROOT, p))) { console.error(`[publish-next] refusing to overwrite existing file: ${p}`); process.exit(1); }
}
for (const p of paths) {
  const dest = path.join(ROOT, p);
  fs.mkdirSync(path.dirname(dest), { recursive: true });
  fs.renameSync(path.join(STAGE, p), dest);
}
fs.writeFileSync(QUEUE, JSON.stringify(queue.slice(1), null, 2) + "\n");
console.log(`[publish-next] published "${entry.name}" (${paths.length} file(s)); ${queue.length - 1} left in queue`);
