import os, sys

ROOT = r"C:\Users\Administrator\Documents\deepseek-harness\default-workspace\WTMate"


def blank(seg: str) -> str:
    return "".join("\n" if ch == "\n" else " " for ch in seg)


def strip_code(src: str) -> str:
    """去掉行注释、块注释、普通字符串、raw 字符串（#"..."# / ##"..."##）、多行字符串"""
    out = []
    i, n = 0, len(src)
    while i < n:
        c = src[i]

        if src.startswith("//", i):
            j = src.find("\n", i)
            if j < 0:
                j = n
            out.append(blank(src[i:j]))
            i = j
            continue

        if src.startswith("/*", i):
            j = src.find("*/", i + 2)
            j = n if j < 0 else j + 2
            out.append(blank(src[i:j]))
            i = j
            continue

        # 计算前缀 # 个数（raw string）
        hashes = 0
        k = i
        while k < n and src[k] == "#":
            hashes += 1
            k += 1

        if k < n and src[k] == '"':
            if src.startswith('"""', k):
                closing = '"""' + "#" * hashes
                j = src.find(closing, k + 3)
                end = n if j < 0 else j + len(closing)
            else:
                closing = '"' + "#" * hashes
                j = k + 1
                while j < n:
                    if hashes == 0 and src[j] == "\\":
                        j += 2
                        continue
                    if src.startswith(closing, j):
                        break
                    j += 1
                end = min(n, j + len(closing))
            out.append(blank(src[i:end]))
            i = end
            continue

        out.append(c)
        i += 1

    return "".join(out)


pairs = {'{': '}', '(': ')', '[': ']'}
report = []

for dirpath, _, files in os.walk(ROOT):
    if '.git' in dirpath:
        continue
    for f in sorted(files):
        if not f.endswith('.swift'):
            continue
        path = os.path.join(dirpath, f)
        rel = os.path.relpath(path, ROOT)
        src = open(path, encoding='utf-8').read()
        code = strip_code(src)

        stack, line, ok = [], 1, True
        for ch in code:
            if ch == '\n':
                line += 1
            elif ch in pairs:
                stack.append((ch, line))
            elif ch in pairs.values():
                if not stack:
                    report.append(f"BAD  {rel}  line {line}: 多余 {ch}")
                    ok = False
                    break
                op, ln = stack.pop()
                if pairs[op] != ch:
                    report.append(f"BAD  {rel}  line {line}: {op}(L{ln}) 与 {ch} 不匹配")
                    ok = False
                    break
        if ok and stack:
            op, ln = stack[-1]
            report.append(f"BAD  {rel}  未闭合 {op} at L{ln}")
            ok = False
        if ok:
            report.append(f"OK   {rel}  ({len(src.splitlines())} 行)")

print("\n".join(report))
bad = [r for r in report if r.startswith("BAD")]
print(f"\n==> {len(report) - len(bad)} 通过 / {len(bad)} 有问题")
sys.exit(1 if bad else 0)
