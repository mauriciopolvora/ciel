import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

process.chdir(fileURLToPath(new URL("../..", import.meta.url)));
const folder = "Resources/WhatsNew";
const list = "whats-new.json";
const videoLimit = 600 * 1024;
const folderLimit = 2 * 1024 * 1024;
const fix = `Make the videos with the Ciel-whats-new-videos artifact of the check job (docs/releasing.md).`;
const problems = [];

let entries = [];
try {
  entries = JSON.parse(readFileSync(join(folder, list), "utf8"));
} catch (error) {
  console.error(
    `check-whats-new: cannot read ${folder}/${list}: ${error instanceof Error ? error.message : error}`,
  );
  process.exit(1);
}

const text = (value) => typeof value === "string" && value.trim() !== "";
const markers = [
  { pattern: /@/, what: "an @, which GitHub turns into a mention" },
  { pattern: /#\d/, what: "a # before a digit, which GitHub turns into a link" },
  { pattern: /\$/, what: "a $, which GitHub can turn into math" },
  { pattern: /:[\w+-]+:/, what: "a :word:, which GitHub turns into an emoji" },
];
const named = new Set();
const versions = new Set();
if (!Array.isArray(entries)) problems.push(`${folder}/${list} must be a list of entries.`);
for (const entry of Array.isArray(entries) ? entries : []) {
  const version = entry?.version;
  if (typeof version !== "string" || !/^\d+\.\d+\.\d+$/.test(version)) {
    problems.push(
      `an entry has the version ${JSON.stringify(version)}, not <major>.<minor>.<patch>.`,
    );
  } else if (versions.has(version)) {
    problems.push(`two entries name version ${version}.`);
  }
  versions.add(version);
  const features = entry?.features;
  if (!Array.isArray(features) || features.length === 0) {
    problems.push(`the entry for ${version} has no features.`);
    continue;
  }
  for (const feature of features) {
    if (!text(feature?.title) || !text(feature?.detail)) {
      problems.push(`a feature of ${version} needs a title and a detail.`);
      continue;
    }
    for (const field of ["title", "detail"]) {
      for (const { pattern, what } of markers) {
        if (pattern.test(feature[field])) {
          problems.push(
            `the ${field} ${JSON.stringify(feature[field])} of ${version} has ${what} in the release notes. Reword it.`,
          );
        }
      }
    }
    if (feature.video === undefined) continue;
    const { file, label } = feature.video ?? {};
    if (typeof file !== "string" || !/^[a-z0-9-]+\.mp4$/.test(file)) {
      problems.push(
        `the video ${JSON.stringify(file)} of ${version} must be a lowercase <name>.mp4 file in ${folder}.`,
      );
      continue;
    }
    if (!text(label) || label.trim().toLowerCase() === feature.title.trim().toLowerCase()) {
      problems.push(
        `the video ${file} of ${version} needs a label that says what the clip shows, not the feature title.`,
      );
    }
    named.add(file);
    if (!existsSync(join(folder, file))) {
      problems.push(`${version} names ${file}, which is not in ${folder}. ${fix}`);
    }
  }
}

let total = 0;
for (const name of readdirSync(folder)) {
  const stats = statSync(join(folder, name));
  if (!stats.isFile()) {
    problems.push(`${folder}/${name} is not a file. The app bundle carries this folder as it is.`);
    continue;
  }
  total += stats.size;
  if (name === list) continue;
  if (!named.has(name)) {
    problems.push(
      `${folder}/${name} is not named by an entry in ${list}, but the app bundle would carry it. Delete it.`,
    );
  } else if (stats.size > videoLimit) {
    problems.push(`${folder}/${name} has ${stats.size} bytes, more than ${videoLimit}. ${fix}`);
  }
}
if (total > folderLimit) {
  problems.push(
    `${folder} has ${total} bytes, more than ${folderLimit}. Delete the entries of old versions.`,
  );
}

if (problems.length) {
  console.error(problems.map((problem) => `check-whats-new: ${problem}`).join("\n"));
  process.exit(1);
}
