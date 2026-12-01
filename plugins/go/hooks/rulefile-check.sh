#!/usr/bin/env bash
# 규칙 파일(AGENTS.md · CLAUDE.md)과 go 스킬(SKILL.md)의 인라인 코드가 가리키는 경로 · 명령이 실제로 있는지 본다.
# 이 파일을 고치면 plugins/go/MAINTENANCE.md 를 따른다.
#
# 쓰기: rulefile-check.sh [--hook] [저장소 루트]      루트 기본값은 CLAUDE_PROJECT_DIR, 없으면 cwd.
#                                                   루트와 한 단계 아래의 AGENTS.md · CLAUDE.md 를 읽는다.
#       rulefile-check.sh --skills <플러그인 루트>    <루트>/skills/*/SKILL.md 의 경로만 본다. 스킬의 명령은 대상 저장소의
#                                                   환경에서 도는 것이라 이 기계의 command -v 로 판정하지 않는다.
# 보는 것: 펜스 밖의 인라인 코드만. 경로는 `/` 가 든 토큰(인라인 하나짜리는 확장자나 끝의 `/` 가 있어야 한다),
#          명령은 첫 낱말이 소문자 명령 모양이고 옵션이나 경로 인자가 붙은 인라인 코드다.
# 못 보는 것: 펜스 안의 명령 · 절대 경로 · `<자리표시>` · 글롭 · 변수가 든 토큰 · 위쪽 디렉토리의 규칙 파일.
# 차단하지 않는다. 늘 exit 0 이고 파일을 고치지 않는다. --hook 이면 어긋남이 있을 때만 짧은 경고를 낸다.
set -u
hook=''; skills=''
while [ $# -gt 0 ]; do
  case "$1" in --hook) hook=1 ;; --skills) skills=1 ;; *) break ;; esac
  shift
done
root=${1:-${CLAUDE_PROJECT_DIR:-$PWD}}
[ -d "$root" ] || exit 0
root=$(CDPATH='' cd -- "$root" && pwd) || exit 0
top=$(git -C "$root" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$root")
tracked=$(git -C "$top" ls-files -co --exclude-standard 2>/dev/null | sed 's|^|/|')

if [ -n "$skills" ]; then
  files=$(ls "$root"/skills/*/SKILL.md 2>/dev/null)
else
  files=$(ls "$root"/AGENTS.md "$root"/CLAUDE.md "$root"/*/AGENTS.md "$root"/*/CLAUDE.md 2>/dev/null)
fi

n=0; bad=''
found() {
  [ -e "$2/$1" ] || [ -e "$root/$1" ] || [ -e "$top/$1" ] && return 0
  case "$1" in ./*|../*) return 1 ;; esac
  printf '%s\n' "$tracked" | grep -qF -- "/$1"
}
pathish() {
  case "$1" in */*) ;; *) return 1 ;; esac
  case "$1" in /*|-*|~*|http*|origin/*|refs/*|*'<'*|*'>'*|*'*'*|*'{'*|*'}'*|*'$'*|*@*|*'|'*|*=*|*:*|*'#'*|*…*|*...*|*'['*|*'('*) return 1 ;; esac
  return 0
}
miss() { bad="$bad$1
"; }

while IFS= read -r f; do
  [ -n "$f" ] || continue
  dir=${f%/*}; rel=${f#"$root"/}
  while IFS="$(printf '\t')" read -r ln span; do
    set -f
    # shellcheck disable=SC2086
    set -- $span
    set +f
    [ $# -gt 0 ] || continue
    if [ $# -eq 1 ]; then
      t=${1%%:[0-9]*}
      pathish "$t" || continue
      case "$t" in */) ;; *) case "${t##*/}" in ?*.?*) ;; *) continue ;; esac ;; esac
      n=$((n + 1))
      found "$t" "$dir" || miss "$rel:$ln: 경로 없음: $t"
      continue
    fi
    cmd=$1; shift
    case "$cmd" in [a-z]*) ;; *) continue ;; esac
    case "$cmd" in *[!a-z0-9_./-]*|*/) continue ;; esac
    args=''; isc=''
    for a in "$@"; do
      case "$a" in '&&'|'||'|';'|'|') break ;; esac
      case "$a" in -*) isc=1 ;; esac
      a=${a%%:[0-9]*}
      pathish "$a" && { isc=1; args="$args $a"; }
    done
    [ -n "$isc" ] || continue
    n=$((n + 1))
    if pathish "$cmd"; then
      found "$cmd" "$dir" || miss "$rel:$ln: 실행 파일 없음: $cmd"
    elif [ -z "$skills" ] && ! command -v "$cmd" >/dev/null 2>&1 && ! found "$cmd" "$dir"; then
      miss "$rel:$ln: 명령 없음: $cmd"
    fi
    for a in $args; do
      found "$a" "$dir" || miss "$rel:$ln: 명령 대상 없음(이 명령은 성공할 수 없다): $cmd … $a"
    done
  done <<EOF
$(awk '/^[[:space:]]*```/ { fence = !fence; next }
       fence { next }
       { s = $0; while (match(s, /`[^`]+`/)) { print NR "\t" substr(s, RSTART + 1, RLENGTH - 2); s = substr(s, RSTART + RLENGTH) } }' "$f")
EOF
done <<EOF
$files
EOF

m=$(printf '%s' "$bad" | grep -c . || true)
if [ -n "$hook" ]; then
  [ "$m" -gt 0 ] || exit 0
  printf '규칙 파일 점검: 가리키는 경로 · 명령 %s개 중 %s개가 없다. 문서와 코드가 다르면 코드를 따르고 어긋난 줄을 보고에 적는다. 규칙 파일은 고치지 않는다.\n' "$n" "$m"
  printf '%s' "$bad" | head -3 | sed 's/^/  /'
  [ "$m" -gt 3 ] && printf '  … 전체: bash %s %s\n' "$0" "$root"
  exit 0
fi
printf '%s' "$bad"
printf '검사 %s개 · 어긋남 %s개 (%s)\n' "$n" "$m" "$root"
exit 0
