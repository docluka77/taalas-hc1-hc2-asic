set -euo pipefail
: "${MB600_BUILD:?}" "${POST_ROUTE:?}" "${POST_INPUT:?}" "${ASAP7:?}"
flow=$(dirname "$(realpath "$0")")
cd "$POST_INPUT"
test -s "$POST_ROUTE/routed.v" && test -s "$POST_ROUTE/routed.odb"
test -f "$POST_ROUTE/drc.rpt" && test ! -s "$POST_ROUTE/drc.rpt"
grep -q 'STORIES_DRT violations=0 routed=1' "$POST_ROUTE/openroad.log"
grep -q 'Induction step proven: SUCCESS' "$MB600_BUILD/proof.log"
mkdir fm_merge
(
  cd fm_merge
  export TMPDIR="$PWD" TMP="$PWD" TEMP="$PWD" XDG_CACHE_HOME="$PWD"
  fm_shell -f "$flow/mb600_fm.tcl" > fm.log 2>&1
)
grep -E '^Verification |Passing compare points|^No unmatched|^Error:' fm_merge/fm.log |tail -7 || :
grep -q '^Verification SUCCEEDED' fm_merge/fm.log
grep -q '^POST_FM_RESULT taalas_sram_mbist_ctrl 1' fm_merge/fm.log
for c in ss tt ff; do
  echo "$(date -Is) $c"
  mkdir "gls_$c"
  (
    cd "gls_$c"
    export TMPDIR="$PWD" TMP="$PWD" TEMP="$PWD" XDG_CACHE_HOME="$PWD"
    bash "$flow/mb600_compile.sh" "$c"
    grep -E '^(Warning|Error)' compile.log|sort|uniq -c | head -12 || :
    rc=0
    args=(-no_save +sdfverbose +HALF_NS=0.300)
    if [ "$c" = tt ]; then args+=(+VCD=active.vcd); fi
    ./simv "${args[@]}" >run.log 2>&1 || rc=$?
    echo "$rc" >status
    grep -E 'MBIST_POST_PASS|Fatal|[Tt]iming violation' run.log |tail -4 || :
    if [ "$c" = tt ]; then
      ./simv -no_save +sdfverbose +REMOVAL_PROBE >probe.log 2>&1 || echo "$?" >probe.status
      grep -E 'PROBE_RESET|RECOVERY_REMOVAL_EVENT|MISSING_RESET_CHECK' probe.log|tail -3 || :
    fi
  )
done
if grep -q MBIST_POST_PASS gls_tt/run.log && ! grep -Eq 'Fatal|[Tt]iming violation|Error-' gls_tt/run.log; then
  mkdir activity
  (cd activity && python3 -B "$flow/post_activity.py" ../gls_tt/active.vcd mbist)
else
  exit 1
fi
for c in ss tt ff; do
  test "$(cat gls_$c/status)" = 0
  grep -q 'MBIST_POST_PASS' "gls_$c/run.log"
  if grep -Eq 'Fatal|[Tt]iming violation|Error-' "gls_$c/run.log"; then exit 1; fi
done
bash "$flow/mb600_removal.sh"
bash "$flow/mb600_precision.sh"
date -Is
