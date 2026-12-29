# 数据、许可与依赖

砚语的自有代码、测试和手工词条按 [MIT 许可证](LICENSE) 提供。随附词表和统计数据分别沿用下列许可。分发源码或应用时保留相关署名、许可和改编说明。应用包内的声明位于 `Contents/Resources`。

| 来源 | 文件及许可 |
|---|---|
| Sun Junyi 的 Jieba | `Words.tsv`、`Initials.tsv` 及其派生表保留 [Jieba MIT 全文](Resources/Jieba-LICENSE.txt) |
| amzxyz 与万象拼音项目贡献者 | `Lattice.yyp`、`Spelling.yyp`、`Pairing.yyp`、`Backoff.yyp` 及其压缩版、`c.bin`、`j256.bin` 按 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 提供，见[万象署名](Resources/Wanxiang-NOTICE.txt) |
| Gloridust 与 WowType 项目贡献者 | `links.bin`、`terms.bin`、`jp.bin`、`rare.bin` 为独立的 [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) 数据，见 [WowType 署名](Resources/WowType-NOTICE.txt)。其中 `rare.bin` 同时保留万象署名 |

正常构建直接使用固定表，离线完成，无需安装 Python 或下载原始模型。生成器、校验命令和中间文件说明见[重建自适应拼音表](Tools/RebuildAdaptive.md)。[资源清单](Resources/adaptive.sha256)列出 16 张自适应表的 SHA-256。

## 基础词表和读音

- [Words.tsv](Resources/Words.tsv) 和 [Initials.tsv](Resources/Initials.tsv) 源自 [jieba 0.42.1](https://pypi.org/project/jieba/0.42.1/) 的 `jieba/dict.txt`。作者 Sun Junyi，保留[上游 MIT 许可全文](Resources/Jieba-LICENSE.txt)。表内只保留基本汉字、1 到 8 字、单字或频数至少 4 的项，用 Foundation 转写，手工校正部分多音字。简拼每组保留频数靠前的 15 个结果。
- [Pinyin.tsv](Resources/Pinyin.tsv) 由 [GeneratePinyin.swift](Tools/GeneratePinyin.swift) 中的手工读音、常用短语与系统 Foundation 字符转写结果生成。它不含用户历史、系统输入法词库或个人学习数据。
- [BuildLexicon.swift](Tools/BuildLexicon.swift) 只读取解压后的词频文本。上游归档的 SHA-256 为 `055ca12f62674fafed09427f176506079bc135638a14e23e25be909131928db2`，原始词频文本的 SHA-256 为 `7197c3211ddd98962b036cdf40324d1ea2bfaa12bd028e68faa70111a88e12a8`。不同系统版本的转写可能有差异，正常构建使用随源码提供的固定表。
- 如需复核文本词表，请在单独的源码副本中操作。将校验过的 `jieba/dict.txt` 存为 `.build/jieba.txt`，从项目根目录依次执行 `swift Tools/BuildLexicon.swift .build/jieba.txt` 和 `swift Tools/GeneratePinyin.swift`。这两步会覆盖副本中上述三张 TSV。
- [PackTables.swift](Tools/PackTables.swift) 用 `Pinyin.tsv` 生成应用内的 `Pinyin.yyp`、`Shortcuts.yyp`、`Readings.yyp`，同时生成全拼、简拼和组句参考表。[PackShared.py](Tools/PackShared.py) 将 Jieba 派生的全拼和简拼表压缩为 `Words.yyp` 与 `Initials.yyp`。[Bound.bin](Resources/Adaptive/Bound.bin) 和 [EditFilter.bin](Resources/Adaptive/EditFilter.bin) 从 `Pinyin.tsv`、`Words.tsv` 派生，分别用于定位查找区间和排除不匹配的拼写。

## 万象拼音词库与语法模型

[万象拼音数据](https://github.com/amzxyz/rime-wanxiang-data)由 amzxyz 与项目贡献者维护。上游的[许可范围说明](https://github.com/amzxyz/rime-wanxiang-data/blob/wanxiang/LICENSE-SCOPE.md)区分原创数据、工具代码和第三方组件。维护者已说明[语法模型的署名与再分发条件](https://github.com/amzxyz/rime-wanxiang-data/issues/61)，并[确认授权涵盖发布资产](https://github.com/amzxyz/rime-wanxiang/discussions/1318)。砚语独立实现转换和查询工具，未引入万象工具代码。含 Jieba 数据的表另保留其 MIT 声明。

- [简体词库](https://github.com/amzxyz/rime-wanxiang-data/releases/tag/dict-nightly)使用 2026-12-25 的 `dicts.zip`，SHA-256 为 `1ddb6a1c5ddb1ccca7409f5e71e873317bfa943baed85343f36c77f5038eaaba`。仅提取 `zi` 和 `jichu`，去掉声调后按音节拼写合并、筛选和量化，结合 Jieba、[技术词](Resources/Technical.lex)、[主题词](Resources/Topics.lex)和手工词类生成 `Lattice.yyp`。
- [万象拼音语法模型](https://github.com/amzxyz/rime-wanxiang-data/releases/tag/LTS)使用 `wanxiang-lts-zh-hans.gram`，SHA-256 为 `f524299e34277883f36068ec2cd036bac91d16656c39f66279c91408aa0a742b`。取部分二至四字搭配分数，分档量化后生成 `Pairing.yyp`。压缩表采用近似查询，偶然命中只影响已有读音路径的评分。
- [Backoff.cpp](Tools/Backoff.cpp) 对同一模型的四字记录统计三个相邻字对，保留至少出现 13 次的 777,026 个双字项，量化后生成 `Backoff.yyp`。计数反映搭配覆盖，不能当作真实语料词频。原始表的 SHA-256 为 `6d58e12ef02e74a8fd28af8ef3d5af0377b732535904656e8fe65e9c0e232037`。[PackBackoff.py](Tools/PackBackoff.py) 生成应用中的压缩回退表和常用字对表 `j256.bin`。
- `Spelling.yyp` 是 `Lattice.yyp` 的反向拼写索引，须成对更新。应用内的词表还包含由回退表计算的词内分值。`c.bin` 合并整句词表、Jieba 词表及拼音读音，用于简拼和混拼检索。

如需核对三张原始组句表，先取得上述 2026-12-25 词库和对应语法模型。把下方示例路径改为实际文件路径，在项目根目录运行命令。脚本使用 Python 3、Clang 和标准库，核对两份输入的摘要，在 `.build/sentence-data` 生成文件并与 `Resources` 中的原始表逐字节比较。上游发布地址会滚动更新，文件名相同也可能无法通过校验。

```sh
bash Tools/build-sentence-data.sh /path/to/2026-12-25/dicts.zip /path/to/wanxiang-lts-zh-hans.gram
```

要核对原始拼写索引，请在单独的源码副本中运行 `python3 -IBS Tools/BuildSpellingIndex.py`。它读取副本的 `Resources/Lattice.yyp` 并覆盖 `Resources/Spelling.yyp`。

## WowType 词级统计

Gloridust 在 [lm-2026.11.09 发布说明](https://github.com/Gloridust/WowType/releases/tag/lm-2026.11.09)中列出训练材料 LCCC 和中文维基百科，模型以 CC BY-SA 4.0 发布。解压后的 `words.lm` 的 SHA-256 为 `42cb7c4a7cededa29b1a9ff105530085529fefff96535cc051341ebd51605dbe`。以下四份独立的改编数据沿用 CC BY-SA 4.0。砚语的生成器和读取器按 MIT 提供。

- [links.bin](Resources/Adaptive/links.bin) 按已有读音表筛选相邻完整词，结合条件分与回退分量化。65,536 个桶各保留至多四对。数值用于排序，不能直接解释为概率。
- [terms.bin](Resources/Adaptive/terms.bin) 根据读音、词典覆盖和常用名词后缀筛选三、四字词，保留读音编号和量化统计。[PackRecall.py](Tools/PackRecall.py) 负责无损重排。
- [jp.bin](Resources/Adaptive/jp.bin) 依照短词编号量化 39,710 项邻接词数量。
- [rare.bin](Resources/Adaptive/rare.bin) 结合 WowType 词对统计和 **2026-12-28** 的万象简体词库，补充整词和末键候选。该版词库与原始组句表的输入不同，详见[筛选方法与校验值](Tools/RareWords.md)。

## 本地评分与句式

- `shape.bin` 保存英文和简混拼字符三元组的量化对数频率差，输入包括系统英文词表、系统手册文件名和 `Words.tsv`。不分发系统词典或手册内容。系统词表版本可能影响复算结果。
- [ChannelCounts.csv](Tools/ChannelCounts.csv) 是开发期在词典上合成键序得到的整数特征计数，不含原始键序、语料或个人记录。离线复核评分系数需 NumPy，见[拟合说明](Tools/FitChannels.md)。
- [CommonTerms.tsv](Resources/CommonTerms.tsv) 和 [CommonOrder.tsv](Resources/CommonOrder.tsv) 是按 MIT 提供的自有词类和句式。[BuildColloquial.py](Tools/BuildColloquial.py) 结合 `Pinyin.tsv`、`Words.tsv`、`c.bin` 的音节编号及 [TermReadings.py](Tools/TermReadings.py) 的多音字校正生成 `Dialogue.bin`。表中不含用户词库、评测答案或联网回复。

## 设计参考

候选路径评分与去重的设计参考了 [librime 1.19.0 的组句实现](https://github.com/rime/librime/blob/1.19.0/src/rime/gear/poet.cc#L103-L299)、[libime 1.1.18 的解码器](https://github.com/fcitx/libime/blob/1.1.18/src/libime/core/decoder.cpp#L185-L235)。本项目独立用 Swift 和 C++ 实现，未复制其代码或随附语言模型。混合输入动词组为独立编写的少量词汇，只用于调整已有候选的顺序。

数据读取参考 [Octagram 的字符编码](https://github.com/lotem/librime-octagram/blob/master/src/gram_encoding.cc)和[数据库布局](https://github.com/lotem/librime-octagram/blob/master/src/gram_db.cc)。语言模型状态与候选保留也参考了 [SunPinyin](https://github.com/sunpinyin/sunpinyin/blob/master/src/ime-core/imi_context.cpp#L389-L534) 和 [libpinyin](https://github.com/libpinyin/libpinyin/blob/main/src/lookup/pinyin_lookup2.cpp)。砚语未分发上述项目的代码。

搜索设计参考 [WowType 的多路径剪枝](https://github.com/Gloridust/WowType/blob/v0.7.18/core/src/beam.rs)和[跨词边界匹配](https://github.com/Gloridust/WowType/blob/v0.7.18/core/src/lib.rs)，未引入其前端或神经权重。

录音首尾的保护策略参考 [Handy v0.10.3 的语音缓冲](https://github.com/cjpais/Handy/blob/v0.10.3/src-tauri/src/audio_toolkit/vad/smoothed.rs)。交互设计研究了 [VoiceInk 的模式设置](https://tryvoiceink.com/docs/mode-settings)、[OpenWhispr 的听写和助手](https://github.com/OpenWhispr/openwhispr/blob/v1.12.8/README.md)与 [FluidVoice 的整理流程](https://github.com/altic-dev/FluidVoice/blob/v1.6.16/README.md)。本项目的音频分析、编辑状态和 AppKit 界面独立实现，不分发上述项目的代码、模型或图形资源。

## 联网服务

联网功能使用 [OpenAI API](https://developers.openai.com/api/docs/)。项目没有附带服务账号、订阅、共享额度或 OpenAI 模型权重。第三方服务遵循各自的条款、[地区要求](https://help.openai.com/en/articles/7947663-chatgpt-and-openai-api-supported-countries-and-territories)和[计费标准](https://developers.openai.com/api/docs/pricing)。
