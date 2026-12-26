mkdir -p .build
self="$(basename "$0" .sh)"
scratch="$(mktemp -d "$PWD/.build/$self.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
failures=0

unpack_copy() {
    rm -rf "$scratch/repo" && mkdir "$scratch/repo" && tar -xf "$scratch/repo.tar" -C "$scratch/repo"
}

edit_copy() {
    (cd "$2" && eval "$3") ||
        { printf '%s: %s: the command that breaks the copy failed.\n' "$self" "$1" >&2; exit 1; }
}

report() {
    local want="$1" name="$2" status="$3" output="$4" text="${5:-}" without="${6:-}"
    if [[ "$status" -ne "$want" || "$output" != *"$text"* || (-n "$without" && "$output" == *"$without"*) ]]; then
        printf 'FAIL %s: exit %s, expected %s with "%s" and without "%s". Output:\n%s\n' "$name" "$status" "$want" "$text" "$without" "$output"
        failures=$((failures + 1))
    fi
}

finish() {
    [[ "$failures" -eq 0 ]] || { printf '%s: %s cases failed\n' "$self" "$failures" >&2; exit 1; }
}
