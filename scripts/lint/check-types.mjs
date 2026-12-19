import { execFileSync, spawnSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { isAbsolute, relative } from "node:path";
import { fileURLToPath } from "node:url";

process.chdir(fileURLToPath(new URL("../..", import.meta.url)));

const baselineFile = "scripts/lint/type-baseline.txt";
const diagnostic = /^(.+?)\(\d+,\d+\): error TS\d+: /;

const fail = (message) => {
  console.error(`check-types: ${message}`);
  process.exit(1);
};

const parseBaseline = (name, text) => {
  const allowed = new Map();
  for (const [index, line] of text.split("\n").entries()) {
    if (line === "") {
      continue;
    }
    const row = /^([1-9]\d*) (\S.*)$/.exec(line);
    if (!row?.[1] || !row[2]) {
      fail(`${name}:${index + 1}: expected <count> <path>, with a count above 0.`);
    } else if (allowed.has(row[2])) {
      fail(`${name}:${index + 1}: ${row[2]} is listed again.`);
    } else {
      allowed.set(row[2], Number(row[1]));
    }
  }
  return allowed;
};

if (!existsSync("node_modules/.bin/knip")) {
  fail("node_modules is missing. Run bun install, then run this again.");
}

const compile = (...flags) => {
  const args = [
    "check",
    "--no-script",
    "-p",
    "tsconfig.json",
    "--build",
    "--incremental=false",
    "--no-pretty",
    "--all",
    ...flags,
  ];
  const run = spawnSync("bun", args, {
    encoding: "utf8",
    env: { ...process.env, FORCE_COLOR: "0", GITHUB_ACTIONS: "false" },
  });
  if (run.error) {
    fail(`cannot run bun check: ${run.error.message}`);
  }
  const [summary, ...counts] = run.stderr.trim().split("\n");
  if (
    run.signal ||
    !/^(?:✓ No type errors in |Found \d+ errors? in )/.test(summary ?? "") ||
    counts.some((line) => line && !/^\s*\d+\s+.+:\d+$/.test(line))
  ) {
    fail(
      `bun ${args.join(" ")} ended with ${run.signal ?? "unexpected output on stderr"}:\n${run.stdout}${run.stderr}`,
    );
  }
  return run;
};

const covered = new Set();
const listing = compile("--listFilesOnly");
if (listing.status !== 0) {
  const diagnostics = listing.stdout.split("\n").filter((line) => diagnostic.test(line));
  fail(`bun check --listFilesOnly failed:\n${diagnostics.join("\n")}\n${listing.stderr}`);
}
for (const line of listing.stdout.split("\n")) {
  if (isAbsolute(line)) {
    covered.add(relative(process.cwd(), line));
  } else if (line !== "" && !line.startsWith("bundled:///libs/")) {
    fail(`bun check --listFilesOnly printed an unexpected line:\n${line}`);
  }
}
const sources = execFileSync("git", ["ls-files", "-z"], { encoding: "utf8" })
  .split("\0")
  .filter((file) => /\.[cm]?[jt]sx?$/.test(file) && !file.startsWith("site/public/assets/lenis/"));
const uncovered = sources.filter((file) => !covered.has(file));
if (uncovered.length > 0) {
  fail(
    `these files are in no project that tsconfig.json references. Add each one to the include list of a project:\n    ${uncovered.join("\n    ")}`,
  );
}

const bypasses = sources.filter(existsSync).flatMap((file) => {
  const text = readFileSync(file, "utf8");
  const comments = text.matchAll(/\/\/+[^\r\n]*|\/\*.*?\*\//gs);
  return [...comments].flatMap(({ 0: comment, index }) => {
    const directive = /^(?:\/\/+|\/\*+)\s*(@ts-(?:nocheck|ignore|expect-error)\b)/.exec(comment);
    const cast =
      comment.startsWith("/**") &&
      /@type\b/.test(comment) &&
      /^\s*\(/.test(text.slice(index + comment.length));
    if (!directive && !cast) {
      return [];
    }
    return [`${file}:${text.slice(0, index).split("\n").length} has ${directive?.[1] ?? comment}`];
  });
});
if (bypasses.length > 0) {
  fail(
    `these lines turn off the type check or cast a type in a JSDoc comment. Fix the type instead:\n    ${bypasses.join("\n    ")}`,
  );
}

const errors = new Map();
const run = compile();
let found = 0;
for (const line of run.stdout.split("\n")) {
  const file = diagnostic.exec(line)?.[1];
  if (file) {
    errors.set(file, [...(errors.get(file) ?? []), line]);
    found++;
  } else if (line !== "" && !(found > 0 && line.startsWith("  "))) {
    fail(`bun check printed a line that is not a type error in a file:\n${run.stdout}`);
  }
}
if ((run.status === 0) !== (found === 0)) {
  fail(`bun check exited ${run.status} with ${found} type errors:\n${run.stdout}`);
}

const allowed = parseBaseline(baselineFile, readFileSync(baselineFile, "utf8"));
const problems = [];
for (const [file, lines] of errors) {
  const limit = allowed.get(file) ?? 0;
  if (lines.length > limit) {
    problems.push(
      `${file} has ${lines.length} type errors, and ${baselineFile} allows ${limit}. Fix the new ones.\n    ${lines.join("\n    ")}`,
    );
  }
}
for (const [file, limit] of allowed) {
  const count = errors.get(file)?.length ?? 0;
  if (count < limit) {
    problems.push(
      `${file} has ${count} type errors, and ${baselineFile} still allows ${limit}. Lower its count to ${count}, or delete its line at 0.`,
    );
  }
}

let base = "";
try {
  base = execFileSync("git", ["merge-base", "HEAD", "origin/main"], {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "ignore"],
  }).trim();
} catch {
  if (process.env.CI) {
    fail("cannot find the merge base with origin/main. Check out with fetch-depth: 0.");
  }
  console.error(
    "check-types: no origin/main, so this run does not compare the baseline with main.",
  );
}
const atBase =
  base &&
  execFileSync("git", ["ls-tree", "--name-only", base, "--", baselineFile], {
    encoding: "utf8",
  }) !== ""
    ? execFileSync("git", ["show", `${base}:${baselineFile}`], { encoding: "utf8" })
    : null;
if (atBase !== null) {
  const before = parseBaseline(`${base}:${baselineFile}`, atBase);
  for (const [file, limit] of allowed) {
    if (limit > (before.get(file) ?? 0)) {
      problems.push(
        `${baselineFile} raises ${file} from ${before.get(file) ?? 0} to ${limit} type errors. The baseline only shrinks: fix the new errors instead.`,
      );
    }
  }
}

if (problems.length > 0) {
  fail(problems.join("\n"));
}
