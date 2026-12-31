#!/usr/bin/env bash
# scripts/gen-marketplace.sh 行为测试：在临时目录里用夹具仓库生成清单，不碰本机真实检出。
# 用法：tests/test_gen_marketplace.sh（失败时退出码为 1）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail=0
check() { # check <描述> <命令...>：命令成功即通过
  local desc="$1"; shift
  if "$@" >/dev/null 2>&1; then echo "ok    $desc"; else echo "FAIL  $desc" >&2; fail=1; fi
}
skill() { mkdir -p "$1"; printf -- '---\nname: %s\ndescription: %s\n---\n' "$(basename "$1")" "$2" > "$1/SKILL.md"; }
save() { git -C "$1" add -A && git -C "$1" -c user.name=t -c user.email=t@example.invalid commit -q -m x; }
repo() { # repo <目录>：建一个默认分支为 main 的检出
  git init -q -b main "$1" && save "$1"
  git -C "$1" update-ref refs/remotes/origin/main HEAD && git -C "$1" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
}

HUB="$TMP/hub"; CO="$TMP/checkouts"; OUT="$HUB/.claude-plugin/marketplace.json"; MX="$CO/maxwell"
mkdir -p "$HUB/scripts" "$CO"; cp "$ROOT/scripts/gen-marketplace.sh" "$ROOT/scripts/registry.sh" "$HUB/scripts/"
skill "$HUB/skills/local-one" "本仓的"
printf 'ext-one owner/ext-one\n' > "$HUB/registry.txt"
skill "$CO/ext-one" "独立仓的"; repo "$CO/ext-one"
skill "$MX/skills/arsenal/mono-a" "第一个"; skill "$MX/skills/arsenal/mono-b" "第二个"
mkdir -p "$MX/skills/arsenal/no-skill"; echo x > "$MX/skills/arsenal/no-skill/a.txt"; echo x > "$MX/skills/arsenal/README.md"; repo "$MX"
gen() { rc=0; out="$(THREEFISH_SKILLS_CHECKOUT_ROOT="$CO" "$HUB/scripts/gen-marketplace.sh" "$@" 2>&1)" || rc=$?; }
says() { printf '%s\n' "$out" | grep -q "$1"; }

# 1. 三类来源各是什么样；maxwell 目录里没有 SKILL.md 的不算
gen
check "生成: 退出码 0" test "$rc" -eq 0
check "生成: 名单与顺序" test "$(jq -r '.plugins[].name' "$OUT" | tr '\n' ' ')" = "local-one mono-a mono-b ext-one "
check "生成: maxwell 里的用 git-subdir，只指到自己的目录" jq -e '.plugins[1] == {name: "mono-a", description: "第一个", source: {source: "git-subdir", url: "https://github.com/ThreeFish-AI/maxwell.git", path: "skills/arsenal/mono-a"}, skills: ["./"]}' "$OUT"
check "生成: 本仓的用相对路径，独立仓的用 github" jq -e '.plugins[0].source == "./skills/local-one" and .plugins[3].source == {source: "github", repo: "owner/ext-one"}' "$OUT"
gen --check; check "--check: 刚生成的一致" test "$rc" -eq 0

# 2. 只认默认分支上提交过的：没提交的改动、别的分支都不进清单
skill "$MX/skills/arsenal/mono-a" "没提交的"; gen --check; check "没提交的改动不进清单" test "$rc" -eq 0
git -C "$MX" switch -q -c topic; save "$MX"; gen --check; check "别的分支不进清单" test "$rc" -eq 0
git -C "$MX" switch -q main

# 3. maxwell 那边加一个：--check 报不一致，重新生成就有
skill "$MX/skills/arsenal/mono-c" "第三个"; save "$MX"
gen --check; check "maxwell 加了一个: --check 退出码 1" test "$rc" -eq 1
gen; check "maxwell 加了一个: 重新生成就有" jq -e 'any(.plugins[]; .name == "mono-c")' "$OUT"

# 4. 同一个名字登记两处
printf 'ext-one owner/ext-one\nmono-a owner/mono-a\n' > "$HUB/registry.txt"; skill "$CO/mono-a" "老仓库里的"; repo "$CO/mono-a"
before="$(cat "$OUT")"; gen
check "登记两处: 退出码 1 并点名" bash -c '[ "$1" -eq 1 ] && printf "%s\n" "$2" | grep -q "mono-a 登记了不止一处"' _ "$rc" "$out"
printf 'ext-one owner/ext-one\n' > "$HUB/registry.txt"

# 5. maxwell 没检出、或默认分支上还没有这个目录：报错并保留原清单（check_skills.sh 靠「读不到本机检出」判跳过）
git -C "$MX" rm -rq skills && git -C "$MX" -c user.name=t -c user.email=t@example.invalid commit -q -m x; gen
check "默认分支上没有那个目录: 退出码 1" test "$rc" -eq 1; check "默认分支上没有那个目录: 说清读不到" says "读不到本机检出"
mv "$MX" "$TMP/moved"; gen
check "maxwell 没检出: 退出码 1" test "$rc" -eq 1; check "maxwell 没检出: 说清读不到" says "读不到本机检出"
check "报错时不改原清单" test "$(cat "$OUT")" = "$before"

[ "$fail" -eq 0 ] && echo "ok  gen-marketplace.sh 全部用例通过"
exit "$fail"
