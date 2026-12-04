import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

process.chdir(fileURLToPath(new URL("../..", import.meta.url)));
const list = "Resources/WhatsNew/whats-new.json";
const [latest, releasing] = process.argv.slice(2);
const pattern = /^\d+\.\d+\.\d+$/;
if (!latest || !releasing || !pattern.test(latest) || !pattern.test(releasing)) {
  console.error(
    "Usage: whats-new-version.mjs <latest release x.y.z> <version being released x.y.z>",
  );
  console.error(
    "Fails when an entry in " + list + " names a version newer than the latest release,",
  );
  console.error("other than the version being released.");
  process.exit(64);
}

const parts = (version) => version.split(".").map(Number);
const newer = (a, b) => {
  const [x, y] = [parts(a), parts(b)];
  for (let index = 0; index < 3; index++) {
    if ((x[index] ?? 0) !== (y[index] ?? 0)) return (x[index] ?? 0) > (y[index] ?? 0);
  }
  return false;
};

let entries;
try {
  entries = JSON.parse(readFileSync(list, "utf8"));
} catch (error) {
  console.error(
    `whats-new-version: cannot read ${list}: ${error instanceof Error ? error.message : error}`,
  );
  process.exit(1);
}
const stray = (Array.isArray(entries) ? entries : [])
  .map((entry) => entry?.version)
  .filter((version) => typeof version === "string" && pattern.test(version))
  .filter((version) => newer(version, latest) && version !== releasing);
if (stray.length) {
  console.error(
    `whats-new-version: ${list} has an entry for ${stray.join(", ")}, newer than the latest release ${latest}, ` +
      `but this release is ${releasing}. Rename the entry to ${releasing}, or release that version.`,
  );
  process.exit(1);
}
