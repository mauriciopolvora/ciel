import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

process.chdir(fileURLToPath(new URL("../..", import.meta.url)));
const list = "Resources/WhatsNew/whats-new.json";
const install =
  "Signed with Developer ID and notarized by Apple. Requires an Apple Silicon Mac. Download Ciel.dmg, open it, and drag Ciel to Applications.";
const [version] = process.argv.slice(2);
if (!version || !/^\d+\.\d+\.\d+$/.test(version)) {
  console.error("Usage: release-notes.mjs <version x.y.z>");
  console.error(
    "Prints the GitHub release notes: the features of the " +
      list +
      " entry for the version, then how to install.",
  );
  process.exit(64);
}

let entries;
try {
  entries = JSON.parse(readFileSync(list, "utf8"));
} catch (error) {
  console.error(
    `release-notes: cannot read ${list}: ${error instanceof Error ? error.message : error}`,
  );
  process.exit(1);
}

const text = (value) => typeof value === "string" && value.trim() !== "";
const valid =
  Array.isArray(entries) &&
  entries.every(
    (entry) =>
      text(entry?.version) &&
      Array.isArray(entry.features) &&
      entry.features.length > 0 &&
      entry.features.every((feature) => text(feature?.title) && text(feature?.detail)),
  );
if (!valid) {
  console.error(
    `release-notes: ${list} is not a list of entries, each with a version and at least one feature with a title and a detail.`,
  );
  process.exit(1);
}

const inline = (value) =>
  value
    .replaceAll(/\s+/g, " ")
    .trim()
    .replaceAll(/[\\`*_[\]<>~&|]/g, String.raw`\$&`);
const features = entries.find((entry) => entry.version === version)?.features ?? [];
const lines = features.map(
  (feature) => `- **${inline(feature.title)}.** ${inline(feature.detail)}`,
);
process.stdout.write(
  lines.length ? `## What's new\n\n${lines.join("\n")}\n\n${install}\n` : `${install}\n`,
);
