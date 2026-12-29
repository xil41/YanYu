# 重建 0.5.23 的自适应拼音表

日常构建直接校验并使用 [Resources/Adaptive](../Resources/Adaptive) 中的 16 张表，无需 Python 或联网。[build.sh](../build.sh) 另从 `.build/reference` 取 `Pinyin.yyp`、`Shortcuts.yyp` 和 `Readings.yyp`，应用共使用 19 张表。仅检查随附资源可在项目根目录运行 `shasum -a 256 -c Resources/adaptive.sha256`。

## 从随附资源复核 12 张表

以下命令在项目根目录执行，需要 macOS 命令行开发工具和 Python 3.9 或更新版本的标准库。保留 Python 断言。输出放在 `.build/verify`，不会覆盖 `Resources`。第一步运行离线测试并生成参考表。

```sh
(
  set -eu
  ./build.sh test
  mkdir -p .build/verify/base .build/verify/final
  python3 -IBS Tools/RebuildAdaptive.py --resources Resources \
    --output .build/verify/base --shape-file Resources/Adaptive/shape.bin
  python3 -IBS Tools/RebuildAdaptive.py --output .build/verify/base --check
  for f in c.bin Backoff.yyp j256.bin Bound.bin shape.bin
  do
    cmp ".build/verify/base/$f" "Resources/Adaptive/$f"
  done

  python3 -IBS Tools/PackPair16.py .build/verify/base/Pairing.yyp .build/verify/final/Pairing.yyp
  python3 -IBS Tools/PackShared.py .build/reference .build/verify/final
  python3 -IBS Tools/PackDense.py .build/reference .build/verify/final
  python3 -IBS Tools/EditFilter.py .build/verify/final/EditFilter.bin
  python3 -IBS Tools/BuildColloquial.py .build/verify/final/Dialogue.bin
  for f in Pairing.yyp Words.yyp Initials.yyp Lattice.yyp Spelling.yyp EditFilter.bin Dialogue.bin
  do
    cmp ".build/verify/final/$f" "Resources/Adaptive/$f"
  done
)
```

`RebuildAdaptive.py` 校验原始表和六份输出。`--check` 只检查这六份输出。其中 **`base/Pairing.yyp` 为 11,604,739 字节的中间表**，再经 `PackPair16.py` 压缩为 11,516,663 字节，才与应用所用格式一致。`PackDense.py` 会自动调用 `PackSentence.py` 和 `PackGraph.py`，同时生成配套的 `Lattice.yyp` 和 `Spelling.yyp`。

这组命令重建 11 张表，并复用经校验的 `shape.bin`。若还要重算这张形态表，去掉 `--shape-file Resources/Adaptive/shape.bin`。中文部分从 `Words.tsv` 按固定种子 4198 采样，英文部分统计 `/usr/share/dict/words` 中的单词和 `/usr/share/man/man{1,5,7,8}` 下的文件名。输出只保留三字符组合的量化对数频率差。系统词表缺失或版本不同可能导致重建失败或校验值不同。

## 使用固定版本的上游数据复核其余 4 张表

准备 [WowType 词级模型](https://github.com/Gloridust/WowType/releases/tag/lm-2026.11.09) 解压后的 `words.lm` 和 2026-12-28 的[万象简体词库](https://github.com/amzxyz/rime-wanxiang-data/releases/tag/dict-nightly) `dicts.zip`，替换下方两个示例路径。两个文件的 SHA-256 见[补充整词与尾键表](RareWords.md)。仅 `BuildWordLinks.py` 和 `BuildRecall.py` 需要当前 Python 环境中可由 `python3 -I` 导入的 NumPy。

```sh
(
  set -eu
  model="/path/to/words.lm"
  dicts="/path/to/2026-12-28/dicts.zip"
  out=.build/verify/final
  mkdir -p "$out"
  shasum -a 256 -c Resources/adaptive.sha256
  python3 -IB Tools/BuildWordLinks.py "$model" --profile balanced \
    --buckets 65536 --out "$out/links.bin" --stats
  python3 -IB Tools/BuildRecall.py "$model" "$out/terms.bin"
  python3 -IBS Tools/BuildJPWeights.py "$model" "$out/jp.bin"
  python3 -IBS Tools/BuildRareWords.py "$dicts" "$model" "$out/rare.bin"
  for f in links.bin terms.bin jp.bin rare.bin
  do
    cmp "$out/$f" "Resources/Adaptive/$f"
  done
)
```

各项 `cmp` 成功时没有输出。若有差异，先检查版本、输入和生成步骤。重建 `Resources` 根目录中的三张原始组句表另需 2026-12-25 的词库及相应语法模型，详见[数据与依赖](../NOTICE.md)。两次发布的 `dicts.zip` 同名，校验值不同。万象下载链接会滚动更新，历史文件可能无法从当前链接取得。
