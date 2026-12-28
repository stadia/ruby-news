#!/usr/bin/env bash
# SNS 게시 모델을 TLC로 검사하고, 결과가 expected.txt와 같은지 본다.
# 종료 코드: 0 = 기대와 같음, 1 = 결과가 달라짐, 2 = 실행 실패, 3 = 모델이 덮는 코드가 동기화 커밋 뒤에 바뀜
set -uo pipefail
cd "$(dirname "$0")" || exit 2
here=$PWD
root=$(git rev-parse --show-toplevel) || exit 2

version=1.7.4
sha=936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88
jar=${TLA2TOOLS:-$HOME/.cache/tlaplus/tla2tools-$version.jar}
if [ ! -f "$jar" ]; then
  mkdir -p "$(dirname "$jar")"
  curl -fsSL -o "$jar.part" "https://github.com/tlaplus/tlaplus/releases/download/v$version/tla2tools.jar" || exit 2
  mv "$jar.part" "$jar"
fi
if [ "$(shasum -a 256 "$jar" | cut -d' ' -f1)" != "$sha" ]; then
  echo "tla2tools.jar 체크섬이 다르다: $jar" >&2
  exit 2
fi
command -v java >/dev/null || { echo "java 11 이상이 필요하다" >&2; exit 2; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# 이름 / 모델을 고치는 sed 식(없으면 -) / cfg / 불변식 → pass, FAIL, ERROR 중 하나를 쓴다
run() {
  local name=$1 edit=$2 cfg=$3 inv=$4 dir="$work/$1-$4" code
  mkdir -p "$dir"
  if [ "$edit" = - ]; then
    cp SocialPosting.tla "$dir/"
  else
    sed "$edit" SocialPosting.tla > "$dir/SocialPosting.tla"
    if cmp -s SocialPosting.tla "$dir/SocialPosting.tla"; then
      echo "$name $inv ERROR(고칠 줄을 못 찾음)" > "$dir/result"; return
    fi
  fi
  { grep -v '^INVARIANT' "cfg/$cfg.cfg"; echo "INVARIANT $inv"; } > "$dir/SocialPosting.cfg"
  (cd "$dir" && java -XX:+UseSerialGC -Djava.io.tmpdir="$dir" -cp "$jar" tlc2.TLC -workers 1 -config SocialPosting.cfg SocialPosting.tla > out.txt 2>&1)
  code=$?
  case $code in
    0) echo "$name $inv pass" ;;
    12) echo "$name $inv FAIL" ;;
    *) echo "$name $inv ERROR($code)"; cat "$dir/out.txt" >&2 ;;
  esac > "$dir/result"
}

for inv in AtMostOnePost NoPostAfterDiscard; do
  for cfg in calm lost_response crash_before_save overlap discard_during_run delete_fails; do
    run "$cfg" - "$cfg" "$inv" &
  done
  wait
done
# 보호 장치를 하나씩 뺀 모델. 평상시(calm)에도 깨져야 검사가 살아 있는 것이다.
run mutant_no_already_posted_guard 's/^AlreadyPosted(r) == .*/AlreadyPosted(r) == FALSE/' calm AtMostOnePost &
run mutant_no_kept_scope 's/^IsKept == .*/IsKept == TRUE/' calm NoPostAfterDiscard &
run mutant_discard_without_delete_job "s/deleteJob' = \"queued\"/deleteJob' = \"done\"/" calm NoPostAfterDiscard &
wait

cat "$work"/*/result | sort > "$work/actual"
column -t "$work/actual"
status=0
if grep -q ERROR "$work/actual"; then
  status=2
elif ! diff <(sort "$here/expected.txt") "$work/actual" > "$work/diff"; then
  echo; echo "기대와 다른 결과 (<는 expected.txt, >는 이번 실행):"; cat "$work/diff"
  status=1
fi

sync=$(sed -n 's/^동기화 커밋: `\([0-9a-f]*\)`.*/\1/p' SKILL.md)
files=$(sed -n '/^## 덮는 코드/,/^## /s/^- `\([^`]*\)`.*/\1/p' SKILL.md)
[ -n "$sync" ] && [ -n "$files" ] || { echo "SKILL.md에서 동기화 커밋이나 덮는 코드를 못 읽었다" >&2; exit 2; }
# shellcheck disable=SC2086
changed=$(git -C "$root" diff --name-only "$sync" -- $files) || exit 2
if [ -n "$changed" ]; then
  echo; echo "동기화 커밋 $sync 뒤에 바뀐 코드. 모델이 아직 맞는지 확인해야 한다:"; echo "$changed"
  [ $status -eq 0 ] && status=3
fi
[ $status -eq 0 ] && { echo; echo "기대와 같다. 덮는 코드도 $sync 그대로다."; }
exit $status
