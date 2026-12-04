import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { readYaml } from "./yaml.mjs";

process.chdir(fileURLToPath(new URL("../..", import.meta.url)));

const file = ".github/dependabot.yml";
const problems = [];
let updates;
if (!existsSync(file)) {
  problems.push(`${file} is missing.`);
} else {
  try {
    const doc = readYaml(file);
    updates = doc?.updates === undefined ? [] : doc.updates;
  } catch (error) {
    problems.push(
      `${file} is not valid YAML: ${error instanceof Error ? error.message : String(error)}`,
    );
  }
}

if (updates !== undefined && !Array.isArray(updates)) {
  problems.push(`${file} has an updates key that is not a list. Set updates to a list of entries.`);
} else if (
  updates?.some((update) => !update || typeof update !== "object" || Array.isArray(update))
) {
  problems.push(
    `${file} has an updates item that is not a map. Replace it with an update entry, or remove it.`,
  );
} else if (updates) {
  if (!updates.some((update) => update["package-ecosystem"] === "github-actions")) {
    problems.push(
      `${file} has no github-actions entry. Add one, so the locked actions and actions.lock get updates.`,
    );
  }
  for (const update of updates) {
    const name = update["package-ecosystem"];
    const want = [
      ["schedule.interval", update.schedule?.interval, "weekly"],
      ["schedule.day", update.schedule?.day, "monday"],
      ["cooldown.default-days", update.cooldown?.["default-days"], 7],
      ["open-pull-requests-limit", update["open-pull-requests-limit"], 3],
      ["rebase-strategy", update["rebase-strategy"], "disabled"],
      ["groups", JSON.stringify(Object.keys(update.groups ?? {})), '["minor-and-patch"]'],
      [
        "groups.minor-and-patch.update-types",
        JSON.stringify(update.groups?.["minor-and-patch"]?.["update-types"] ?? []),
        '["minor","patch"]',
      ],
    ];
    for (const [key, days] of Object.entries(update.cooldown ?? {})) {
      if (key.endsWith("-days") && key !== "default-days" && !(days >= 7)) {
        problems.push(`${file} ${name} entry has cooldown.${key}: ${days}. Set it to 7 or more.`);
      }
    }
    for (const [key, value, expected] of want.filter(([, value, expected]) => value !== expected)) {
      problems.push(
        `${file} ${name} entry has ${key}: ${value ?? "(none)"}. Set it to ${expected}.`,
      );
    }
  }
}

if (problems.length) {
  console.error(problems.map((problem) => `check-dependabot: ${problem}`).join("\n"));
  process.exit(1);
}
