# 补充整词与尾键表

日常构建使用随源码提供的 `Resources/Adaptive/rare.bin`。在项目根目录执行以下命令可离线复核，保留原始文件。需要 Python 3 标准库和两份固定版本的上游数据。

```sh
mkdir -p .build
python3 -IBS Tools/BuildRareWords.py /path/to/dicts.zip /path/to/words.lm .build/rare-check.bin
cmp .build/rare-check.bin Resources/Adaptive/rare.bin
shasum -a 256 .build/rare-check.bin
```

| 输入 | SHA-256 |
|---|---|
| [万象拼音简体词典](https://github.com/amzxyz/rime-wanxiang-data/releases/tag/dict-nightly) 2026-12-28 的 dicts.zip，仅用 zi 和 jichu | `bf3d930084092dc45502abebe1a6576258fd03bfd8dc0a697c5d12e972cc7e5d` |
| [WowType 词级模型](https://github.com/Gloridust/WowType/releases/tag/lm-2026.11.09) 解压后的 words.lm | `42cb7c4a7cededa29b1a9ff105530085529fefff96535cc051341ebd51605dbe` |
| 本项目 Resources/Lattice.yyp，读取已覆盖的键序 | `f6ba4b97d779df04104996d7df364157889ff90454c8c7a37bee4082e77d08d2` |

万象及 WowType 的原始数据分别按 CC BY 4.0 与 CC BY-SA 4.0 提供，派生的 rare.bin 按 CC BY-SA 4.0 提供。保留项目 [NOTICE.md](../NOTICE.md)、[万象署名](../Resources/Wanxiang-NOTICE.txt)和 [WowType 署名](../Resources/WowType-NOTICE.txt)。万象的发布附件会滚动更新，生成器拒绝散列不匹配的上游文件。不要用其他版本覆盖发布数据。

先选每个缺一末键前缀的高频整词，再对原表缺少的拼音，用语料词频和词级模型中不同左右邻词的数量筛选补充项。构建不读评测题、模型回答或个人记录。表内对同音词仅保留最高分，补充 148,152 个原 Lattice 没有的全拼键。每个字连同具体读音一起编码，按出现次数分配编号。宽度由各条目的编号与量化分值决定。用 2 到 7 位的标签选择记录编码，短标签留给高频格式。第一个字和后续字可以使用不同的编号宽度。每 64 个桶共用一个有符号基准偏移，桶内的地址扣除基准和每桶 8 字节的线性偏移后存成一个字节。读取时验证文件头和长度，检查偏移、记录边界与读音编号，最终逐字母核实全拼或只缺一个末键才返回。运行时直接读取内存映射文件，按需解码桶内记录。

当前输出共 213,308 条、4,851 个字音编号、131,072 个桶，1,269,772 字节。SHA-256 为 `6415aa2993c9af4aa53e3280ec97f9199e0304eef9e925dc52bc0234129a4aac`。与 1,357,194 字节的原表对比，目录减少 24,576 字节，记录减少 62,846 字节。保持原有选词预算、词序及分值。

Swift 对照测试覆盖 415,609 种完整或只缺一个尾键的键序，包括 6,117 种两类同时命中的情况。另测 319,650 种未命中前缀、150,000 种未命中随机键序和 13 条边界输入。所有 885,272 次查询的完整候选、补全候选、分数及空值均与原表一致。词条能否排到首选还取决于后续排序。
