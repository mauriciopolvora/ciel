import { fileURLToPath } from "node:url";
import { isDeepStrictEqual } from "node:util";
import { readYaml } from "./yaml.mjs";

process.chdir(fileURLToPath(new URL("../..", import.meta.url)));

const file = ".github/workflows/checks.yml";
const problems = [];
let jobs = {};
try {
  jobs = readYaml(file).jobs ?? {};
} catch (error) {
  problems.push(
    `${file} is not valid YAML: ${error instanceof Error ? error.message : String(error)}`,
  );
}

const lookupIf =
  "github.event_name == 'push' || github.event.pull_request.head.repo.full_name == github.repository";
const restore = /^actions\/cache\/restore@v\d+\.\d+\.\d+$/;
const save = /^actions\/cache\/save@v\d+\.\d+\.\d+$/;
const passed = jobs.passed;
const outputs = passed?.outputs ?? {};
const steps = passed?.steps ?? [];
const jobNames = Object.keys(outputs).map((output) => output.replaceAll("_", "-"));
if (!passed) {
  problems.push(`${file} has no passed job, which looks up the passes that a run can reuse.`);
}
const recordRun = `hash=$(bash scripts/job-inputs.sh "$JOB")\nmkdir -p ".build/passed/$JOB"\necho "$RUN" >".build/passed/$JOB/run"\necho "hash=$hash" >>"$GITHUB_OUTPUT"\n`;
const checkout = /^actions\/checkout@v\d+\.\d+\.\d+$/;
const checksOut = (job, jobSteps) => {
  const first = jobSteps[0];
  if (
    !checkout.test(first?.uses ?? "") ||
    first.with?.ref !== undefined ||
    first.with?.repository !== undefined
  ) {
    problems.push(
      `job ${job} does not start with an actions/checkout step of the commit of the run (no ref, no repository), so its inputs can differ from the inputs of the lookup.`,
    );
  }
};
if (passed) {
  const closedRun =
    'echo "::error::This pull request is closed, so this run checks nothing. Reopen it to check it again."\nexit 1\n';
  if (
    steps[0]?.if !==
      "github.event_name == 'pull_request' && github.event.pull_request.state != 'open'" ||
    steps[0]?.run !== closedRun
  ) {
    problems.push(
      "the passed job does not start with a step that fails on a closed pull request, so an edit of a closed pull request could pass gate.",
    );
  }
  checksOut("passed", steps.slice(1));
  if (steps[1]?.with?.["fetch-depth"] !== 2) {
    problems.push(
      "the checkout of the passed job does not have fetch-depth: 2, so its merged step cannot read the parent of the commit and never reuses a result.",
    );
  }
  const inputs = steps.find((step) => step.id === "inputs");
  const inputsRun = `for job in ${jobNames.join(" ")}; do\n  hash=$(bash scripts/job-inputs.sh "$job")\n  echo "\${job//-/_}=$hash" >>"$GITHUB_OUTPUT"\ndone\n`;
  if (inputs?.run !== inputsRun) {
    problems.push(
      `the passed job has no step with the id inputs and the run ${JSON.stringify(inputsRun)}, so a lookup can use another key than the save.`,
    );
  }
}

const editIf =
  "github.event_name == 'pull_request' && github.event.action == 'edited' && github.event.changes.base == null && github.event.pull_request.head.repo.full_name == github.repository";
const editRun = `bash scripts/earlier-pass.sh "$HEAD" ${jobNames.join(" ")}`;
const edit = steps.find((step) => step.id === "edit");
if (passed) {
  if (edit?.if !== editIf) {
    problems.push(
      `the passed job has no step with the id edit and the condition ${editIf}, so an edit of the base or of a fork pull request could reuse a result that judged another merge commit.`,
    );
  }
  if (
    edit?.run !== editRun ||
    edit?.env?.HEAD !== "${{ github.event.pull_request.head.sha }}" ||
    edit?.env?.GH_TOKEN !== "${{ github.token }}"
  ) {
    problems.push(
      `the edit step of the passed job does not run ${editRun} with HEAD set to the head sha and GH_TOKEN to github.token, so an edit could skip a macOS job that it does not judge.`,
    );
  }
  if (passed.permissions?.actions !== "read") {
    problems.push(
      "the passed job does not have the permission actions: read, so its edit step cannot read the earlier runs.",
    );
  }
}

const mergedRun = `timeout 120 bash scripts/merged-pass.sh ${jobNames.join(" ")} || echo "The lookup failed, so this run reuses no result of a pull request."`;
const merged = steps.find((step) => step.id === "merged");
if (passed) {
  if (merged?.if !== "github.event_name == 'push'") {
    problems.push(
      "the passed job has no step with the id merged and the condition github.event_name == 'push', so another event could reuse the results of a merged pull request.",
    );
  }
  if (
    merged?.run !== mergedRun ||
    !isDeepStrictEqual(merged?.env, { GH_TOKEN: "${{ github.token }}" })
  ) {
    problems.push(
      `the merged step of the passed job does not run ${mergedRun} with only GH_TOKEN set, to github.token, so a push to main could skip a macOS job that it does not judge, or fail on an API error.`,
    );
  }
  if (passed.permissions?.["pull-requests"] !== "read") {
    problems.push(
      "the passed job does not have the permission pull-requests: read, so its merged step cannot read the merged pull request.",
    );
  }
  // WARNING: a save in the passed job gives main a pass that no macOS job of the run made, so the job has these saves and no other step after merged.
  const saves = Object.keys(outputs).map((output) => {
    const job = output.replaceAll("_", "-");
    return {
      if: `steps.merged.outputs.reuse == 'true' && steps.${output}.outputs.cache-hit != 'true'`,
      with: {
        path: `.build/passed/${job}`,
        key: `ciel-passed-${job}-\${{ steps.inputs.outputs.${output} }}`,
      },
    };
  });
  const last = steps.slice(steps.indexOf(merged) + 1);
  const isSave = (step) => save.test(step.uses ?? "");
  if (
    !last.every(isSave) ||
    steps.filter(isSave).length !== saves.length ||
    !isDeepStrictEqual(
      last.map((step) => ({ if: step.if, with: step.with })),
      saves,
    )
  ) {
    problems.push(
      `the passed job does not end with its merged step and then one actions/cache/save step for each output, in the order of the outputs: ${JSON.stringify(saves)}. Another save could give main a pass that no job made, and a missing one leaves main with no pass for later pull requests.`,
    );
  }
}

for (const [output, value] of Object.entries(outputs)) {
  const job = output.replaceAll("_", "-");
  const where = `passed output ${output}`;
  const reuse = `\${{ (steps.edit.outputs.reuse == 'true' || steps.merged.outputs.reuse == 'true') && 'true' || steps.${output}.outputs.cache-hit }}`;
  if (value !== reuse) {
    problems.push(`${where} is ${JSON.stringify(value)}. Set it to ${reuse}.`);
  }
  const lookup = steps.find((step) => step.id === output);
  if (!lookup || !restore.test(lookup.uses ?? "")) {
    problems.push(`${where} has no actions/cache/restore step with the id ${output}.`);
  } else {
    if (lookup.if !== lookupIf) {
      problems.push(
        `the lookup ${output} has the condition ${JSON.stringify(lookup.if)}. Set it to ${lookupIf}, so a fork pull request never reads a pass that an earlier commit of it saved, and a manual run always runs ${job} in full.`,
      );
    }
    if (
      lookup.with?.path !== `.build/passed/${job}` ||
      lookup.with?.key !== `ciel-passed-${job}-\${{ steps.inputs.outputs.${output} }}`
    ) {
      problems.push(
        `the lookup ${output} reads ${JSON.stringify(lookup.with)}, not the path .build/passed/${job} and the key of the inputs of ${job}.`,
      );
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
    problems.push(
      `job ${job} runs on ${JSON.stringify(target["runs-on"])}. Set runs-on to ${runsOn}.`,
    );
  }
  const skip = `needs.passed.outputs.${output} != 'true'`;
  const jobSteps = target.steps ?? [];
  if (target["continue-on-error"] !== undefined) {
    problems.push(
      `job ${job} has continue-on-error, so it can save a pass after a failed step. Remove it.`,
    );
  }
  jobSteps.forEach((step, index) => {
    if (step["continue-on-error"] !== undefined) {
      problems.push(
        `job ${job} step ${index + 1} (${step.name ?? step.uses ?? step.run}) has continue-on-error, so the job can save a pass after that step failed. Remove it.`,
      );
    }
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
    problems.push(
      `job ${job} does not end with an actions/cache/save step with the condition ${skip}, which saves the pass only after every step passed.`,
    );
  } else if (
    last.with?.path !== `.build/passed/${job}` ||
    last.with?.key !== `ciel-passed-${job}-\${{ steps.record.outputs.hash }}`
  ) {
    problems.push(
      `job ${job} saves ${JSON.stringify(last.with)}, not the path .build/passed/${job} and the key of the inputs of ${job}.`,
    );
  }
  if (record?.id !== "record" || record?.env?.JOB !== job || record?.run !== recordRun) {
    problems.push(
      `job ${job} has no step with the id record, JOB: ${job} and the run ${JSON.stringify(recordRun)} before its save step.`,
    );
  }
  checksOut(job, jobSteps);
  const prune = `bash scripts/job-inputs.sh --prune ${job}`;
  if (jobSteps[1]?.run !== prune || jobSteps[1]?.if !== skip) {
    problems.push(
      `job ${job} does not run ${prune} right after its checkout, so it can read a file that its key does not cover and reuse a stale pass.`,
    );
  }
}

for (const [job, body] of Object.entries(jobs)) {
  const named = Object.keys(outputs).some((output) => output.replaceAll("_", "-") === job);
  if (/macos/.test(String(body?.["runs-on"] ?? "")) && !named) {
    problems.push(
      `job ${job} runs on macOS but has no output in the passed job. Add a lookup for it, or run it on ubuntu-latest.`,
    );
  }
}

if (problems.length) {
  for (const problem of problems) {
    console.error(`check-pass-reuse: ${problem}`);
  }
  process.exit(1);
}
console.log(
  `check-pass-reuse: ok, ${Object.keys(outputs).length} macOS jobs reuse a pass only on the same inputs and never on a fork pull request or a manual run, an edit of the title or the body reuses their newest result on the head, and a push to main reuses those of its merged pull request`,
);
