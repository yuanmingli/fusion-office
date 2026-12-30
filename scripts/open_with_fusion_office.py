#!/usr/bin/env python3
"""Open documents through the installed Fusion Office launcher.

Codex should use this entry point when it opens a document on the user's
behalf. Passing the application explicitly avoids relying on Launch Services
defaults, which can vary between clients even when Finder is configured
correctly.
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import subprocess
import sys


APP_NAME = "Microsoft Office From Windows.app"


def supported_extensions() -> set[str]:
    catalog_path = Path(__file__).resolve().parents[1] / "assets" / "fusion-office" / "office-formats.json"
    catalog = json.loads(catalog_path.read_text(encoding="utf-8"))
    return {
        extension.lower()
        for family in catalog.values()
        for extension in family["extensions"]
    }


def build_command(paths: list[str]) -> list[str]:
    app = Path.home() / "Applications" / APP_NAME
    if not app.is_dir():
        raise FileNotFoundError(f"未找到已安装的 {APP_NAME}：{app}")
    if not paths:
        raise ValueError("请至少指定一个 Word、Excel 或 PowerPoint 文件。")

    allowed = supported_extensions()
    resolved: list[str] = []
    for raw in paths:
        path = Path(raw).expanduser().resolve(strict=True)
        if not path.is_file():
            raise ValueError(f"不是可打开的文件：{path}")
        extension = path.suffix.lower().lstrip(".")
        if extension not in allowed:
            raise ValueError(f"当前入口不处理 .{extension or '(无后缀)'} 文件：{path.name}")
        resolved.append(str(path))
    return ["/usr/bin/open", "-a", str(app), "--", *resolved]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="用 VMware Fusion 中的 Windows Office 打开文档")
    parser.add_argument("paths", nargs="+", help="Word、Excel 或 PowerPoint 文件路径")
    parser.add_argument("--dry-run", action="store_true", help="只打印命令，不启动应用")
    args = parser.parse_args(argv)
    try:
        command = build_command(args.paths)
    except (FileNotFoundError, OSError, ValueError, json.JSONDecodeError) as exc:
        print(str(exc), file=sys.stderr)
        return 2
    if args.dry_run:
        print(json.dumps(command, ensure_ascii=False))
        return 0
    subprocess.Popen(command)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
