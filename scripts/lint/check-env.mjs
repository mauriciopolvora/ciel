import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

process.chdir(fileURLToPath(new URL("../..", import.meta.url)));
if (process.argv.length > 2) {
  console.error(
    "Usage: node scripts/lint/check-env.mjs\nFails on each CIEL_ environment variable that only one tracked file names and that the file does not set.",
  );
  process.exit(64);
}

const grep = spawnSync(
  "git",
  [
    "grep",
    "--no-color",
    "--no-column",
    "-z",
    "-n",
    "-I",
    "-o",
    "-E",
    String.raw`\bCIEL_[A-Za-z0-9_]+\b`,
  ],
  { encoding: "utf8", maxBuffer: 64 * 1024 * 1024 },
);
if (grep.error || (grep.status !== 0 && grep.status !== 1)) {
  console.error(`check-env: git grep failed: ${grep.error?.message ?? grep.stderr.trim()}`);
  process.exit(2);
}

const uses = new Map();
for (const line of grep.stdout.split("\n").filter(Boolean)) {
  const [file, number, name] = line.split("\0");
  const files = uses.get(name) ?? new Map();
  if (!files.has(file)) files.set(file, Number(number));
  uses.set(name, files);
}

const setters = (name) => [
  new RegExp(String.raw`^\s*(?:export\s+|env\s+)?(?:[A-Za-z_]\w*=\S*\s+)*${name}=`, "m"),
  new RegExp(String.raw`^\s*(?:-\s*)?${name}:\s`, "m"),
  new RegExp(String.raw`process\.env(?:\.${name}|\[["']${name}["']\])\s*=(?!=)`),
  new RegExp(String.raw`setenv\(\s*"${name}"`),
];

const problems = [];
for (const [name, files] of [...uses].sort(([a], [b]) => a.localeCompare(b))) {
  if (files.size > 1) continue;
  const [[file, line]] = files;
  const text = readFileSync(file, "utf8");
  if (setters(name).some((setter) => setter.test(text))) continue;
  problems.push(
    `${file}:${line} reads ${name}, but no other tracked file names it, so nothing sets it and nobody knows it is there. Delete the override and keep its default, or set it where the script runs (a workflow env, or the script that calls it), or name it in the doc that says when to set it.`,
  );
}

for (const problem of problems) console.error(`check-env: ${problem}`);
process.exit(problems.length > 0 ? 1 : 0);
