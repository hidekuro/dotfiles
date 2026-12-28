#!/bin/zsh

set -e

cd "$(dirname "$0")/.." || exit 1
REPO_ROOT=$(pwd)
CLAUDE_DIR="${HOME}/.claude"

echo "Setting up Claude Code configuration..."

mkdir -p "${CLAUDE_DIR}"

ln -snf "${REPO_ROOT}/claude/CLAUDE.md" "${CLAUDE_DIR}/CLAUDE.md"
echo "  Linked ~/.claude/CLAUDE.md"

# マシン固有のスキルを残すため、skills/ ディレクトリ全体ではなくスキル単位でリンクする
SKILLS_SRC="${REPO_ROOT}/claude/skills"
SKILLS_DEST="${CLAUDE_DIR}/skills"

mkdir -p "${SKILLS_DEST}"

# 改名・削除したスキルが起動候補に残らないよう、dotfiles を指したままリンク先が無くなったリンクを消す
for link_path in "${SKILLS_DEST}"/*(N@); do
  if [[ "$(readlink "${link_path}")" == "${SKILLS_SRC}/"* && ! -e "${link_path}" ]]; then
    rm "${link_path}"
  fi
done

# 同じ名前のマシン固有のスキルを消さないよう、dotfiles を指すリンク以外が置いてあれば警告して飛ばす
for skill_path in "${SKILLS_SRC}"/*(N/); do
  skill_name="${skill_path:t}"
  skill_dest="${SKILLS_DEST}/${skill_name}"
  if [[ -e "${skill_dest}" || -L "${skill_dest}" ]] && [[ "$(readlink "${skill_dest}")" != "${SKILLS_SRC}/"* ]]; then
    echo "  Warning: skipped skill ${skill_name}; ~/.claude/skills/${skill_name} already exists and is not a link into dotfiles" >&2
    continue
  fi
  ln -snf "${skill_path}" "${skill_dest}"
  echo "  Linked skill: ${skill_name}"
done

# マシン固有の hook を残すため、hooks/ ディレクトリ全体ではなくファイル単位でリンクする
HOOKS_SRC="${REPO_ROOT}/claude/hooks"
HOOKS_DEST="${CLAUDE_DIR}/hooks"

mkdir -p "${HOOKS_DEST}"

for link_path in "${HOOKS_DEST}"/*(N@); do
  if [[ "$(readlink "${link_path}")" == "${HOOKS_SRC}/"* && ! -e "${link_path}" ]]; then
    rm "${link_path}"
  fi
done

for hook_path in "${HOOKS_SRC}"/*(N.); do
  hook_name="${hook_path:t}"
  hook_dest="${HOOKS_DEST}/${hook_name}"
  if [[ -e "${hook_dest}" || -L "${hook_dest}" ]] && [[ "$(readlink "${hook_dest}")" != "${HOOKS_SRC}/"* ]]; then
    echo "  Warning: skipped hook ${hook_name}; ~/.claude/hooks/${hook_name} already exists and is not a link into dotfiles" >&2
    continue
  fi
  ln -snf "${hook_path}" "${hook_dest}"
  echo "  Linked hook: ${hook_name}"
done

# settings.json には業務用の permissions やマーケットプレイスも入るので、ファイルごとではなく hooks 節だけを dotfiles の内容で置き換える
# settings.json だけに足した hook も消えるので、置き換える前に差分を表示し、元のファイルを settings.json.bak に残す
SETTINGS="${CLAUDE_DIR}/settings.json"
SETTINGS_HOOKS="${REPO_ROOT}/claude/settings-hooks.json"

if (( $+commands[jq] )); then
  [[ -f "${SETTINGS}" ]] || echo '{}' > "${SETTINGS}"
  if ! diff -u <(jq -S '.hooks' "${SETTINGS}") <(jq -S '.hooks' "${SETTINGS_HOOKS}"); then
    cp "${SETTINGS}" "${SETTINGS}.bak"
    jq --slurpfile src "${SETTINGS_HOOKS}" '.hooks = $src[0].hooks' "${SETTINGS}" > "${SETTINGS}.tmp"
    mv "${SETTINGS}.tmp" "${SETTINGS}"
    echo "  Replaced hooks in ~/.claude/settings.json (previous file: ~/.claude/settings.json.bak)"
  fi
else
  echo "  jq not found; skipped registering hooks in ~/.claude/settings.json"
fi

# hook から呼ぶ textlint は、node_modules をリポジトリに置かないよう ~/.claude/textlint に npm でインストールする
TEXTLINT_SRC="${REPO_ROOT}/claude/textlint"
TEXTLINT_DEST="${CLAUDE_DIR}/textlint"

mkdir -p "${TEXTLINT_DEST}"
cp "${TEXTLINT_SRC}/package.json" "${TEXTLINT_SRC}/.textlintrc.json" "${TEXTLINT_DEST}/"

# npm ci は node_modules を消して取り直すので、dot pull のたびに待たされないよう lock が変わったときだけ実行する
if cmp -s "${TEXTLINT_SRC}/package-lock.json" "${TEXTLINT_DEST}/package-lock.json"; then
  echo "  textlint in ~/.claude/textlint is up to date"
elif (( $+commands[npm] )); then
  cp "${TEXTLINT_SRC}/package-lock.json" "${TEXTLINT_DEST}/"
  # 途中で失敗したときに次の実行でやり直すよう、lock を消して変更ありの扱いに戻す
  if ! (cd "${TEXTLINT_DEST}" && npm ci --silent --no-audit --no-fund); then
    rm "${TEXTLINT_DEST}/package-lock.json"
    exit 1
  fi
  echo "  Installed textlint into ~/.claude/textlint"
else
  echo "  npm not found; skipped textlint install (textlint hooks do nothing until installed)"
fi

# grow-harness・refactor-harness・share-harness・leak-guard は、ほかの人にも配るプラグイン harness-toolkit から入れる
if (( $+commands[claude] && $+commands[jq] )); then
  # 開発中に手元のディレクトリから足した同じ名前のマーケットプレイスがあると、取得元の違う add は失敗するので、名前があれば足さない
  if ! jq -e 'has("hidekuro")' "${CLAUDE_DIR}/plugins/known_marketplaces.json" >/dev/null 2>&1; then
    claude plugin marketplace add hidekuro/harness-toolkit
  fi
  # claude の起動には数秒かかり dot pull のたびに待たされるので、入っていないときと、GitHub に新しいコミットがあるときだけ実行する
  if ! jq -e '.plugins | has("harness-toolkit@hidekuro")' "${CLAUDE_DIR}/plugins/installed_plugins.json" >/dev/null 2>&1; then
    claude plugin install harness-toolkit@hidekuro
  elif jq -e '.hidekuro.source.source == "github"' "${CLAUDE_DIR}/plugins/known_marketplaces.json" >/dev/null; then
    installed_commit=$(jq -r '.plugins["harness-toolkit@hidekuro"][0].gitCommitSha // empty' "${CLAUDE_DIR}/plugins/installed_plugins.json")
    # 通信できないときは空になり、更新せずに先へ進む
    latest_commit=$(git ls-remote https://github.com/hidekuro/harness-toolkit.git HEAD 2>/dev/null | cut -f 1)
    if [[ -n "${installed_commit}" && -n "${latest_commit}" && "${installed_commit}" != "${latest_commit}" ]]; then
      if ! claude plugin marketplace update hidekuro || ! claude plugin update harness-toolkit@hidekuro; then
        echo "  Warning: failed to update the harness-toolkit plugin" >&2
      fi
    fi
  fi
else
  echo "  claude or jq not found; skipped installing the harness-toolkit plugin"
fi

echo ""
echo "✓ Claude Code setup complete!"
