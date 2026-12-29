#!/usr/bin/env python3
"""description に日本語を含まない Bash コマンドを、実行前に拒否する PreToolUse フック。

承認のプロンプトでユーザーが読むのは description なので、英語の description は読まれずに拒まれる。拒否して日本語で書き直させる。
description のない呼び出しは、書き直す対象がないので通す。
"""
import json
import re
import sys

JAPANESE = re.compile(r"[\u3040-\u30ff\u4e00-\u9fff]")


def main() -> int:
    try:
        data = json.load(sys.stdin)
    except json.JSONDecodeError:
        return 0

    if data.get("tool_name") != "Bash":
        return 0

    description = data.get("tool_input", {}).get("description", "")
    if not description or JAPANESE.search(description):
        return 0

    output = {
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": (
                "Bash の description が日本語で書かれていません。"
                "承認のプロンプトでユーザーが読む説明なので、日本語で書き直してください。"
            ),
        }
    }
    print(json.dumps(output, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
