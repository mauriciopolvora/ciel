const results = "${{ join(needs.*.result, ' ') }}";

export const gateForms = [
  {
    use: "Strict, for a workflow whose jobs never skip: gate passes only when every job it needs passed",
    env: { RESULTS: results },
    run: `set -f
echo "job results: $RESULTS"
if [ -z "\${RESULTS//[[:space:]]/}" ]; then
  echo "gate needs no job, so it judged nothing"
  exit 1
fi
for result in $RESULTS; do
  if [ "$result" != success ]; then
    echo "a job that gate needs ended with $result, not success"
    exit 1
  fi
done
`,
  },
  {
    use: "Skips pass, for a workflow whose jobs skip on purpose (the lxl-infra form): gate fails when a job it needs failed or was cancelled",
    env: {
      RESULTS: results,
      FAILED: "${{ contains(needs.*.result, 'failure') || contains(needs.*.result, 'cancelled') }}",
    },
    run: `echo "Job results: $RESULTS"
[[ "$FAILED" == false ]]
`,
  },
];
