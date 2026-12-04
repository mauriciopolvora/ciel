import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join, relative } from "node:path";

const skillDir = join(import.meta.dirname, "..");
const repoRoot = join(skillDir, "../../..");
const skill = relative(repoRoot, skillDir);
const features = join(skillDir, "features");
const problems = [];
const say = (file, text) => problems.push(`${skill}/features/${file}: ${text}`);

const script = readFileSync(join(skillDir, "scripts/ciel-verify.sh"), "utf8");
const all = script.match(/^ {4}all\)\n {8}for name in ([a-z -]+); do$/m);
const listed = script.match(/^ {4}([a-z| -]+)\) ;;\n {4}all\)$/m);
if (!all || !listed) {
  problems.push(
    `${skill}/scripts/ciel-verify.sh: cannot find the journey list of journey(). Update check-features.mjs with the new shape.`,
  );
}
const journeys = all?.[1]?.split(" ") ?? [];
const accepted = listed?.[1]?.split("|").map((name) => name.trim()) ?? [];
if (all && listed && journeys.join(" ") !== accepted.join(" ")) {
  problems.push(
    `${skill}/scripts/ciel-verify.sh: journey all runs ${journeys.join(" ")}, but journey accepts ${accepted.join(" ")}.`,
  );
}
for (const name of journeys.filter(
  (name) => !script.includes(`\njourney_${name.replaceAll("-", "_")}() {\n`),
)) {
  problems.push(
    `${skill}/scripts/ciel-verify.sh: journey ${name} has no function journey_${name.replaceAll("-", "_")}().`,
  );
}

const harness = { "site.md": "Playwright Test" };
const files = readdirSync(features).filter((name) => name.endsWith(".md") && name !== "README.md");
const readme = readFileSync(join(features, "README.md"), "utf8");

const headings = (text) => text.split("\n").flatMap((line) => line.match(/^## (.+)$/)?.[1] ?? []);
const sections = (text) => {
  const found = new Map();
  let name = null;
  for (const line of text.split("\n")) {
    const heading = line.match(/^## (.+)$/);
    if (heading) {
      name = heading[1];
      found.set(name, []);
    } else if (name) found.get(name)?.push(line);
  }
  return found;
};
const step = String.raw`\*\*[^*]+\*\*`;
const proof = new RegExp(
  `^- .+ Driven by (${step}(?:(?:, ${step})*,? and ${step})?)(?: in \\[[^\\]]+\\]\\(\\./([a-z-]+\\.md)\\))?\\.$`,
);
const steps = (lines) =>
  new Set(lines.flatMap((line) => line.match(/^- \*\*(.+?)\.\*\* /)?.[1] ?? []));
const parsed = new Map(
  files.map((file) => [file, sections(readFileSync(join(features, file), "utf8"))]),
);
const driving = (found) =>
  [...found.keys()].find((name) => name.startsWith("Driving it with ")) ?? "";

for (const [file, found] of parsed) {
  const text = readFileSync(join(features, file), "utf8");
  const tool = harness[file] ?? "ciel-verify.sh";
  const want = [
    "Sub-features",
    "How to get to it (user POV)",
    `Driving it with ${tool}`,
    "Gotchas",
  ];
  const order = headings(text);
  if (order.join("\n") !== want.join("\n")) {
    say(
      file,
      `has the H2s ${order.join(", ")}. A feature file has exactly ${want.join(", ")}, in this order.`,
    );
  }
  const [title = "", ...blocks] = (text.split("\n## ")[0] ?? "")
    .split(/\n\s*\n/)
    .map((block) => block.trim())
    .filter(Boolean);
  const paragraph = blocks[0] ?? "";
  if (!/^# [^\n]+$/.test(title) || blocks.length !== 1 || /^(#|- |\* |\d+\. )/m.test(paragraph)) {
    say(file, "does not start with an H1 and one paragraph on what the user sees.");
  }
  if (!(found.get("Sub-features") ?? []).some((line) => line.startsWith("- ")))
    say(file, "lists no sub-feature under Sub-features.");
  const drive = (found.get(driving(found)) ?? []).filter((line) => line.trim());
  if (drive[0] !== "Preconditions:")
    say(file, `its ${driving(found) || "Driving"} section does not start with Preconditions:.`);
  const lines = (found.get("How to get to it (user POV)") ?? []).filter((line) => line.trim());
  for (const line of lines.filter((line) => !line.startsWith("- "))) {
    say(
      file,
      `the line "${line}" under How to get to it (user POV) is not an entry point. Write each entry point as "- <how>. Driven by **<Step>**." or "- <how>. Not covered: <why>."`,
    );
  }
  const entries = lines.filter((line) => line.startsWith("- "));
  if (entries.length === 0) say(file, "lists no entry point under How to get to it (user POV).");
  for (const entry of entries) {
    const covered = entry.match(/ Not covered: \S/);
    const driven = entry.match(proof);
    if (entry.split(" Driven by ").length > 2)
      say(
        file,
        `the entry point "${entry}" says Driven by more than once. Name each step in one Driven by.`,
      );
    if (covered && entry.includes(" Driven by "))
      say(file, `the entry point "${entry}" says both Driven by and Not covered. Split it.`);
    if (!covered && (!driven || entry.split(" Driven by ").length > 2)) {
      say(
        file,
        `the entry point "${entry}" names no proof. End it with "Driven by **<Step>**.", "Driven by **<Step>** and **<Step>**.", "Driven by **<Step>** in [<file>](./<file>)." or "Not covered: <the precondition that is missing>."`,
      );
      continue;
    }
    if (!driven || covered) continue;
    const target = driven[2] ?? file;
    const names = [...(driven[1] ?? "").matchAll(/\*\*(.+?)\*\*/g)].map((match) => match[1]);
    if (!parsed.has(target))
      say(file, `the entry point "${entry}" names ${target}, which is not a feature file.`);
    const known = steps(parsed.get(target)?.get(driving(parsed.get(target) ?? new Map())) ?? []);
    for (const name of names.filter((name) => parsed.has(target) && !known.has(name))) {
      say(
        file,
        `the entry point "${entry}" names the step **${name}**, but ${target} has no step "- **${name}.**".`,
      );
    }
  }
  if (!readme.includes(`](./${file})`))
    say(file, "is not listed under Features in features/README.md.");
  if (!(file in harness) && !journeys.includes(file.replace(/\.md$/, ""))) {
    say(
      file,
      `has no journey. Add ${file.replace(/\.md$/, "")} to journey() in ciel-verify.sh, or rename the file to its journey.`,
    );
  }
}
for (const name of journeys.filter((name) => !existsSync(join(features, `${name}.md`)))) {
  problems.push(`${skill}/scripts/ciel-verify.sh: journey ${name} has no features/${name}.md.`);
}

if (problems.length) {
  process.stderr.write(
    `check-features: ${problems.length} problem(s).\n${problems.map((problem) => `- ${problem}`).join("\n")}\n`,
  );
  process.exit(1);
}
process.stdout.write(
  `check-features: ${files.length} feature files, ${journeys.length} journeys, every entry point names its proof.\n`,
);
