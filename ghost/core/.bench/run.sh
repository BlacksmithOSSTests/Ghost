#!/usr/bin/env bash
# Benchmark of the mocha plugin built from main against plain mocha. Not for merge. Run from ghost/core.
set -u
SAMPLE="$1"
KEY="rc-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}-s${SAMPLE}"
mkdir -p /tmp/bench
MOCHA="$(node -p "require.resolve('mocha/bin/mocha.js')")"
PLUGIN="node_modules/@useblacksmith/mocha/dist/mocha/src/cli.js"
settle() { for i in $(seq 1 120); do ls -d /tmp/blacksmith-save-* "${TMPDIR:-/tmp}"/blacksmith-save-* >/dev/null 2>&1 || break; sleep 0.5; done; }
one() { # name plugin(on|off) key
  local name="$1" plugin="$2" key="$3" start end rc
  local args=(--reporter json --reporter-option "output=/tmp/bench/$name.json" --require tsx --require=./test/utils/overrides.js --exit --trace-warnings --recursive --extension=test.js,test.ts ./test/unit --timeout=2000)
  rm -f blacksmith-mocha.json
  start=$(date +%s.%N)
  if [ "$plugin" = off ]; then
    node "$MOCHA" "${args[@]}" > "/tmp/bench/$name.log" 2>&1; rc=$?
  else
    echo "{\"cacheKey\": \"$key\"}" > blacksmith-mocha.json
    node "$PLUGIN" run -- "${args[@]}" > "/tmp/bench/$name.log" 2>&1; rc=$?
  fi
  end=$(date +%s.%N)
  echo "BENCH run=$name sample=$SAMPLE secs=$(echo "$end - $start" | bc) exit=$rc"
  grep -a '\[blacksmith\]' "/tmp/bench/$name.log" | sed 's/^[^[]*//' | cut -c1-3000 | head -20
  [ -s "/tmp/bench/$name.json" ] || echo '{"failures":[],"tests":[],"stats":{"tests":0,"passes":0,"failures":0,"pending":0,"duration":0}}' > "/tmp/bench/$name.json"
  node -e '
    const fs = require("fs"), path = require("path");
    const r = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    const rel = (t) => path.relative(process.cwd(), t.file || "") + " > " + t.fullTitle;
    const failed = r.failures.map(rel).sort();
    const files = new Set(r.tests.map((t) => t.file));
    fs.writeFileSync(process.argv[2], JSON.stringify({ failed }));
    console.log("BENCHRES run=" + process.argv[3] + " ranfiles=" + files.size + " tests=" + r.stats.tests + " passed=" + r.stats.passes + " failed=" + r.stats.failures + " pending=" + r.stats.pending + " mocha_ms=" + r.stats.duration);
  ' "/tmp/bench/$name.json" "/tmp/bench/$name.failed.json" "$name" || true
  settle
}
one warm-off off -
one warm-on on "$KEY-warm"
one baseline off -
one first on "$KEY"
one unchanged on "$KEY"
cmp() { node -e '
  const fs = require("fs");
  const a = JSON.parse(fs.readFileSync("/tmp/bench/" + process.argv[1] + ".failed.json", "utf8"));
  const b = JSON.parse(fs.readFileSync("/tmp/bench/" + process.argv[2] + ".failed.json", "utf8"));
  const missed = a.failed.filter((t) => !b.failed.includes(t));
  const extra = b.failed.filter((t) => !a.failed.includes(t));
  console.log("BENCHCMP " + process.argv[2] + " baseline_failed=" + a.failed.length + " on_failed=" + b.failed.length + " missed=" + missed.length + " extra=" + extra.length);
  for (const t of missed) console.log("MISSED " + t);
  for (const t of extra) console.log("EXTRA " + t);
' "$1" "$2"; }
# A file a few spec files load.
sed -i "s#return new SafeString(readingTime);#return new SafeString(readingTime + ' ');#" core/frontend/helpers/reading_time.js
git diff --stat -- core
one leaf-baseline off -
one leaf on "$KEY"
cmp leaf-baseline leaf
git checkout -- core/frontend/helpers/reading_time.js
# A file loaded before the first spec file.
sed -i 's#allowedOccurancy = stringToTest.length / 2;#allowedOccurancy = stringToTest.length / 4;#' core/server/lib/validate-password.js
git diff --stat -- core
one change-baseline off -
one change on "$KEY"
cmp change-baseline change
git checkout -- core/server/lib/validate-password.js
if [ "$SAMPLE" = 1 ]; then
  python3 .bench/capture_store.py /tmp/captured 48731 & STORE=$!
  sleep 1
  BLACKSMITH_TEST_RECORDS_URL=http://127.0.0.1:48731 BLACKSMITH_VM_TOKEN=fake-vm-token one capture on "$KEY-capture"
  sleep 3; kill $STORE
  python3 .bench/inspect_capture.py /tmp/captured ghost core server test/unit node_modules .test. .js tryghost mocha validate models should returns http /home/ localhost BlacksmithOSSTests Ghost
fi
rm -f blacksmith-mocha.json
exit 0
