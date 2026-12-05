import { execFileSync } from "node:child_process";
import { existsSync, lstatSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

process.chdir(fileURLToPath(new URL("../..", import.meta.url)));
const file = "scripts/lint/folders.json";
const shape = `${file} is not {"limit": <whole number above 0>, "exceptions": {}}. Fix it, and put each folder that may pass the limit in exceptions as "<folder>/": {"why": "<reason>"}, with "max": <count> when the folder must shrink.`;
const problems = [];
const slash = 0x2f;

function present(path) {
  try {
    return lstatSync(path, { throwIfNoEntry: false });
  } catch (error) {
    if (
      error instanceof Error &&
      "code" in error &&
      (error.code === "ENOTDIR" || error.code === "ELOOP")
    ) {
      return undefined;
    }
    throw error;
  }
}

function parentOf(path) {
  const index = path.lastIndexOf(slash);
  return index < 0 ? undefined : path.subarray(0, index);
}

const realFolders = new Map();
function realFolder(folder) {
  if (!folder) {
    return true;
  }
  const key = folder.toString("latin1");
  if (!realFolders.has(key)) {
    realFolders.set(key, realFolder(parentOf(folder)) && Boolean(present(folder)?.isDirectory()));
  }
  return realFolders.get(key);
}

function counted(path) {
  if (!realFolder(parentOf(path))) {
    return false;
  }
  const stat = present(path);
  return Boolean(stat?.isFile() || stat?.isSymbolicLink());
}

function gitPaths() {
  const output = execFileSync("git", ["ls-files", "-z", "-co", "--exclude-standard"], {
    maxBuffer: 1024 ** 3,
  });
  const paths = new Map();
  for (let start = 0; start < output.length;) {
    const end = output.indexOf(0, start);
    const path = output.subarray(start, end < 0 ? output.length : end);
    start = end < 0 ? output.length : end + 1;
    if (path.length) {
      paths.set(path.toString("latin1"), path);
    }
  }
  return paths.values();
}

const wholeAbove = (value, floor) => Number.isInteger(value) && value > floor;
const isObject = (value) => typeof value === "object" && value !== null && !Array.isArray(value);
const folderKey = (folder) =>
  folder === "./"
    ? folder
    : folder.endsWith("/") &&
      folder
        .split("/")
        .slice(0, -1)
        .every((part) => part && part !== "." && part !== "..");

function readConfig() {
  if (!existsSync(file)) {
    problems.push(`${file} is missing. Write {"limit": 40, "exceptions": {}} to it.`);
    return undefined;
  }
  let config;
  try {
    config = JSON.parse(readFileSync(file, "utf8"));
  } catch {
    problems.push(shape);
    return undefined;
  }
  const keys = isObject(config) ? Object.keys(config).sort().join() : "";
  if (keys !== "exceptions,limit" || !wholeAbove(config.limit, 0) || !isObject(config.exceptions)) {
    problems.push(shape);
    return undefined;
  }
  for (const [folder, exception] of Object.entries(config.exceptions)) {
    if (!folderKey(folder)) {
      problems.push(
        `${file} names ${folder}. Write each folder as git shows it, with a / at the end and no ./ or //, like "src/server/", and the root as "./".`,
      );
    } else if (!isObject(exception)) {
      problems.push(`${file}: the exception for ${folder} must be {"why": "<reason>"}.`);
    } else {
      for (const key of Object.keys(exception).filter((key) => key !== "why" && key !== "max")) {
        problems.push(
          `${file}: the exception for ${folder} has the key ${key}. Use only why and max.`,
        );
      }
      if (typeof exception.why !== "string" || !exception.why.trim()) {
        problems.push(
          `${file}: the exception for ${folder} needs a why: the tool that reads the folder flat, or the PR that splits it.`,
        );
      }
      if ("max" in exception && !wholeAbove(exception.max, config.limit)) {
        problems.push(
          `${file}: the max of ${folder} must be a whole number above the limit of ${config.limit}.`,
        );
      }
    }
  }
  return config;
}

const git = (...args) =>
  execFileSync("git", args, { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] }).trim();

function mainExceptions() {
  try {
    git("rev-parse", "--verify", "--quiet", "origin/main");
  } catch {
    return undefined;
  }
  const base = git("merge-base", "HEAD", "origin/main");
  if (!git("ls-tree", "--name-only", base, "--", file)) {
    return {};
  }
  try {
    const exceptions = JSON.parse(git("show", `${base}:${file}`)).exceptions;
    return isObject(exceptions) ? exceptions : undefined;
  } catch {
    return undefined;
  }
}

const bytesOf = (folder) => Buffer.from(folder, "utf8").toString("latin1");
const utf8 = new TextDecoder("utf-8", { fatal: true });
function shown(key) {
  const bytes = Buffer.from(key, "latin1");
  try {
    return utf8.decode(bytes);
  } catch {
    return [...bytes]
      .map((byte) =>
        byte < 0x20 || byte > 0x7e
          ? `\\x${byte.toString(16).padStart(2, "0")}`
          : String.fromCodePoint(byte),
      )
      .join("");
  }
}

const config = readConfig();
if (config && !problems.length) {
  const counts = new Map();
  for (const path of gitPaths()) {
    if (counted(path)) {
      const parent = parentOf(path);
      const key = parent ? `${parent.toString("latin1")}/` : "./";
      counts.set(key, (counts.get(key) ?? 0) + 1);
    }
  }

  const { limit, exceptions } = config;
  const byKey = new Map(
    Object.entries(exceptions).map(([folder, exception]) => [bytesOf(folder), exception]),
  );
  for (const [key, count] of counts) {
    const exception = byKey.get(key);
    const folder = shown(key);
    if (count > limit && !exception) {
      problems.push(
        `${folder} has ${count} files, more than the limit of ${limit} in ${file}. Move its files into subfolders by feature (read the imports to find the groups) until each folder has ${limit} or fewer. Add an exception with a why only when a tool must read the folder flat.`,
      );
    } else if (exception?.max !== undefined && count > exception.max) {
      problems.push(
        `${folder} has ${count} files, but its exception in ${file} allows ${exception.max}. Move files into subfolders by feature. Do not raise the max.`,
      );
    }
  }
  for (const [folder, exception] of Object.entries(exceptions)) {
    const count = counts.get(bytesOf(folder)) ?? 0;
    if (count <= limit) {
      problems.push(
        `${folder} has ${count} files, the limit of ${limit} or fewer. Remove its exception from ${file}.`,
      );
    } else if (exception.max !== undefined && count < exception.max) {
      problems.push(`${folder} has ${count} files. Lower its max in ${file} to ${count}.`);
    }
  }

  const main = mainExceptions();
  for (const [folder, { max }] of Object.entries(main ? exceptions : {})) {
    const old = Object.hasOwn(main, folder) && isObject(main[folder]) ? main[folder] : undefined;
    const oldMax = Number.isInteger(old?.max) ? old.max : undefined;
    if (max !== undefined && !old) {
      problems.push(
        `${folder} has a max in ${file}, but origin/main has no exception for it. Move files into subfolders by feature instead of a new max.`,
      );
    } else if (max === undefined && oldMax !== undefined) {
      problems.push(
        `${folder} has no max in ${file}, but origin/main allows ${oldMax}. Keep a max of ${oldMax} or lower until the folder has ${limit} files or fewer, then remove its exception.`,
      );
    } else if (max !== undefined && oldMax !== undefined && max > oldMax) {
      problems.push(
        `${folder} has a max of ${max} in ${file}, but origin/main allows ${oldMax}. Move files into subfolders by feature. Do not raise the max.`,
      );
    }
  }
}

if (problems.length) {
  console.error(problems.map((problem) => `check-folders: ${problem}`).join("\n"));
  process.exit(1);
}
