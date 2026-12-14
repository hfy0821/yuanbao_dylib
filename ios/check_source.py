#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""对 ios/src 下的 Objective-C 源码做无编译器的静态自检：
1) 括号 / 注释 / 字符串配平
2) @interface / @implementation / @end 配对
3) [self sel] / [self_ sel] / [ClassName sel] 的第一段选择器是否有定义
"""
import ast
import json
import re
import sys
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent
SRC = ROOT / "src"

TARGETS = r"(?:self|self_|YBUi|YBWeb|YBEngine|YBStore|YBPanel|YBItem)"


def strip_noise(text: str) -> str:
    out = []
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                i += 1
        elif c == "/" and i + 1 < n and text[i + 1] == "*":
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                i += 1
            i += 2
        elif c == '"':
            i += 1
            while i < n:
                if text[i] == "\\":
                    i += 2
                    continue
                if text[i] == '"':
                    i += 1
                    break
                i += 1
        elif c == "'":
            i += 1
            while i < n:
                if text[i] == "\\":
                    i += 2
                    continue
                if text[i] == "'":
                    i += 1
                    break
                i += 1
        else:
            out.append(c)
            i += 1
    return "".join(out)


METHOD_RE = re.compile(r"^\s*[-+]\s*\([^)]*\)\s*([A-Za-z_][A-Za-z0-9_]*(?::[A-Za-z0-9_]*)*)", re.M)
CALL_RE = re.compile(r"\[\s*" + TARGETS + r"\s+([A-Za-z_][A-Za-z0-9_]*)\s*(:?)")

# 系统/运行时方法，不要求在本工程定义
IGNORE = {
    "alloc", "init", "new", "class", "shared", "description", "copy", "mutableCopy",
    "retain", "release", "autorelease", "dealloc", "respondsToSelector",
    "conformsToProtocol", "performSelector", "isKindOfClass", "isMemberOfClass",
}


def validate_default_rules():
    path = SRC / "YBRules.m"
    text = path.read_text(encoding="utf-8", errors="replace")
    literals = re.findall(r'@("(?:\\.|[^"\\])*")', text)
    if not literals:
        raise ValueError("YBRules.m 中未找到 Objective-C 字符串字面量")
    content = "".join(ast.literal_eval(item) for item in literals)
    start = content.find("{")
    if start < 0:
        raise ValueError("未找到内置 JSON 对象起始位置")
    content = content[start:]
    parsed = json.loads(content)
    tasks = parsed.get("tasks")
    if not isinstance(tasks, list) or not tasks:
        raise ValueError("规则 JSON 的 tasks 必须是非空数组")
    for index, task in enumerate(tasks):
        if not isinstance(task, dict) or not task.get("id") or not isinstance(task.get("steps"), list):
            raise ValueError("tasks[%d] 结构不完整" % index)
        for step_index, step in enumerate(task["steps"]):
            if not isinstance(step, dict) or not step.get("action"):
                raise ValueError("tasks[%d].steps[%d] 缺少 action" % (index, step_index))
    return len(tasks)


def main():
    files = sorted(SRC.glob("*.h")) + sorted(SRC.glob("*.m"))
    if not files:
        print("没有找到源码文件")
        return 1

    try:
        task_count = validate_default_rules()
        print("内置规则 JSON：有效（%d 个任务）" % task_count)
    except (ValueError, SyntaxError, json.JSONDecodeError) as error:
        print("内置规则 JSON：失败：%s" % error)
        return 2

    stripped = {p: strip_noise(p.read_text(encoding="utf-8", errors="replace")) for p in files}

    with_args, plain = set(), set()
    for text in stripped.values():
        for m in METHOD_RE.finditer(text):
            sig = m.group(1)
            if ":" in sig:
                with_args.add(sig.split(":")[0])
            else:
                plain.add(sig)

    print("== 文件 ==")
    for p in files:
        print("  %-14s %4d 行" % (p.name, len(p.read_text(encoding='utf-8', errors='replace').splitlines())))
    print("\n== 定义：带参方法 %d 个 / 无参方法 %d 个 ==" % (len(with_args), len(plain)))

    total = 0
    print("\n== 自检 ==")
    for path, text in stripped.items():
        problems = []

        for open_ch, close_ch, name in (("{", "}", "花括号"), ("(", ")", "圆括号"), ("[", "]", "方括号")):
            depth = 0
            min_depth = 0
            for ch in text:
                if ch == open_ch:
                    depth += 1
                elif ch == close_ch:
                    depth -= 1
                    min_depth = min(min_depth, depth)
            if depth != 0:
                problems.append("%s 不配平：净差 %+d" % (name, depth))
            if min_depth < 0:
                problems.append("%s 提前闭合" % name)

        n_iface = len(re.findall(r"@interface\b", text))
        n_impl = len(re.findall(r"@implementation\b", text))
        n_end = len(re.findall(r"@end\b", text))
        if n_end != n_iface + n_impl:
            problems.append("@end 数量不符：@interface=%d @implementation=%d @end=%d" % (n_iface, n_impl, n_end))

        missing = []
        for m in CALL_RE.finditer(text):
            name, colon = m.group(1), m.group(2)
            if name in IGNORE:
                continue
            if colon == ":":
                if name not in with_args:
                    missing.append("[... %s: ...]" % name)
            else:
                if name not in plain and name not in with_args:
                    missing.append("[... %s]" % name)

        if missing:
            uniq = sorted(set(missing))
            problems.append("选择器未定义 %d 处：%s" % (len(uniq), ", ".join(uniq[:12])))

        if problems:
            total += len(problems)
            print("[%s]" % path.name)
            for item in problems:
                print("   - " + item)
        else:
            print("[%s] OK" % path.name)

    print("\n问题总数：%d" % total)
    return 0 if total == 0 else 2


if __name__ == "__main__":
    sys.exit(main())
