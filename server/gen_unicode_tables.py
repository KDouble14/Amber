"""生成 Dart 分词器需要的 Unicode 表（标点 / 控制符 / 组合标记范围 + 拉丁字母去重音映射）。
输出 app/lib/core/unicode_tables.dart。只在升级 Unicode 版本时重跑。"""
import os
import sys
import unicodedata

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "app", "lib", "core", "unicode_tables.dart")
MAX = 0xFFFF  # 整个 BMP（全角标点如 ！：， 在 U+FF00–U+FFEF）


def ranges(cats, upto=MAX):
    out = []
    start = None
    for cp in range(0, upto + 1):
        ch = chr(cp)
        if unicodedata.category(ch) in cats:
            if start is None:
                start = cp
        elif start is not None:
            out.append((start, cp - 1))
            start = None
    if start is not None:
        out.append((start, upto))
    return out


def fmt(rs):
    # 扁平表：起、止交替，Dart 端按对二分
    return ", ".join(f"0x{a:X}, 0x{b:X}" for a, b in rs)


def main():
    punct = ranges({"Pc", "Pd", "Ps", "Pe", "Pi", "Pf", "Po"})
    ctrl = ranges({"Cc", "Cf"})
    marks = ranges({"Mn", "Me"})
    # 拉丁字母：预组成 → 去重音后的基底（NFD 后去掉 Mn）
    decomp = {}
    for cp in range(0xC0, 0x300):
        ch = chr(cp)
        nfd = unicodedata.normalize("NFD", ch)
        base = "".join(c for c in nfd if not unicodedata.combining(c))
        if base != ch and len(base) == 1 and base.isalpha():
            decomp[cp] = base
    lines = [
        "// 由 server/gen_unicode_tables.py 生成（Python unicodedata",
        f"// {unicodedata.unidata_version}）。不要手改。",
        "// Unicode 类别 P*（标点）",
        "const List<int> kPunctRanges = [" + fmt(punct) + "];",
        "// Unicode 类别 Cc / Cf（控制符 / 格式符），制表、换行、回车除外",
        "const List<int> kControlRanges = [" + fmt(ctrl) + "];",
        "// Unicode 类别 Mn / Me（组合标记），去重音时直接丢弃",
        "const List<int> kMarkRanges = [" + fmt(marks) + "];",
        "// 预组成拉丁字母 → 去重音后的基底（NFD 去标记）",
        "const Map<int, int> kLatinDecomp = {" + ", ".join(f"0x{k:X}: 0x{ord(v):X}" for k, v in decomp.items()) + "};",
    ]
    with open(OUT, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print(f"written {OUT}: punct {len(punct)} ranges, ctrl {len(ctrl)}, marks {len(marks)}, decomp {len(decomp)}")


if __name__ == "__main__":
    sys.exit(main())
