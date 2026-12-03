import { fileURLToPath } from "node:url";
import { readYaml } from "./yaml.mjs";

process.chdir(fileURLToPath(new URL("../..", import.meta.url)));

const file = ".github/workflows/checks.yml";
const problems = [];
let jobs = {};
try {
  jobs = readYaml(file).jobs ?? {};
} catch (error) {
  problems.push(`${file} is not valid YAML: ${error instanceof Error ? error.message : String(error)}`);
}

const restore = /^actions\/cache\/restore@[0-9a-f]{40}$/;
const save = /^actions\/cache\/save@[0-9a-f]{40}$/;
const passed = jobs.passed;
const outputs = passed?.outputs ?? {};
const steps = passed?.steps ?? [];
if (!passed) {
  problems.push(`${file} has no passed job, which looks up the passes that a run can reuse.`);
}

for (const [output, value] of Object.entries(outputs)) {
  const job = output.replaceAll("_", "-");
  const where = `passed output ${output}`;
  if (value !== `\${{ steps.${output}.outputs.cache-hit }}`) {
    problems.push(`${where} is ${JSON.stringify(value)}. Set it to the cache-hit of the step with the id ${output}.`);
  }
  const lookup = steps.find((step) => step.id === output);
  if (!lookup || !restore.test(lookup.uses ?? "")) {
    problems.push(`${where} has no actions/cache/restore step with the id ${output}.`);
  } else {
    if (lookup.if !== "github.event_name != 'push'") {
      problems.push(
        `the lookup ${output} has the condition ${JSON.stringify(lookup.if)}. Set it to github.event_name != 'push', so a push run to main, which release.yml needs, always runs ${job} in full.`,
      );
    }
    if (lookup.with?.path !== `.build/passed/${job}` || lookup.with?.key !== `ciel-passed-${job}-\${{ steps.tree.outputs.tree }}`) {
      problems.push(`the lookup ${output} reads ${JSON.stringify(lookup.with)}, not the path .build/passed/${job} and the key of ${job} on the tree.`);
    }
  }

  const target = jobs[job];
  if (!target) {
    problems.push(`${where} names the job ${job}, which ${file} does not have.`);
    continue;
  }
  const needs = [target.needs ?? []].flat();
  if (!needs.includes("passed")) {
    problems.push(`job ${job} does not need passed.`);
  }
  const runsOn = `\${{ needs.passed.outputs.${output} == 'true' && 'ubuntu-latest' || 'macos-15' }}`;
  if (target["runs-on"] !== runsOn) {
    problems.push(`job ${job} runs on ${JSON.stringify(target["runs-on"])}. Set runs-on to ${runsOn}.`);
  }
  const skip = `needs.passed.outputs.${output} != 'true'`;
  const jobSteps = target.steps ?? [];
  jobSteps.forEach((step, index) => {
    const allowed = [skip, `\${{ !cancelled() && ${skip} }}`, `\${{ always() && ${skip} }}`];
    if (!allowed.includes(step.if)) {
      problems.push(
        `job ${job} step ${index + 1} (${step.name ?? step.uses ?? step.run}) has the condition ${JSON.stringify(step.if)}. Set it to ${skip}, or to \${{ !cancelled() && ${skip} }} or \${{ always() && ${skip} }}, so a reused pass runs no step on Linux.`,
      );
    }
  });
  const last = jobSteps.at(-1);
  const record = jobSteps.at(-2);
  if (!last || !save.test(last.uses ?? "") || last.if !== skip) {
    problems.push(`job ${job} does not end with an actions/cache/save step with the condition ${skip}, which saves the pass only after every step passed.`);
  } else if (last.with?.path !== `.build/passed/${job}` || last.with?.key !== `ciel-passed-${job}-\${{ steps.record.outputs.tree }}`) {
    problems.push(`job ${job} saves ${JSON.stringify(last.with)}, not the path .build/passed/${job} and the key of ${job} on the tree.`);
  }
  if (record?.id !== "record" || record?.env?.JOB !== job) {
    problems.push(`job ${job} has no step with the id record and JOB: ${job} before its save step.`);
  }
}

for (const [job, body] of Object.entries(jobs)) {
  const named = Object.keys(outputs).some((output) => output.replaceAll("_", "-") === job);
  if (/macos/.test(String(body?.["runs-on"] ?? "")) && !named) {
    problems.push(`job ${job} runs on macOS but has no output in the passed job. Add a lookup for it, or run it on ubuntu-latest.`);
  }
}

if (problems.length) {
  for (const problem of problems) {
    console.error(`check-pass-reuse: ${problem}`);
  }
  process.exit(1);
}
console.log(`check-pass-reuse: ok, ${Object.keys(outputs).length} macOS jobs reuse a pass only on a pull request`);
