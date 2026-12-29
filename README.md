# 砚语 YanYu

**macOS 原生中文输入法 · 0.5.23**
Swift、C++ 和 InputMethodKit 实现的本地拼音输入，支持按需开启 GPT 纠错、续写和语音成稿。

输入 `nihao`，按空格选中「你好」。全拼、简拼、混拼、常见错键和中英文混输都可以离线使用。联网时，砚语先给本地候选，再根据返回时机和本地候选的置信度使用 GPT 建议。按下空格不会等待网络，迟到的回复不会改写已经上屏的文字。

本仓库以 0.5.23 为基础，公开版使用通用示例词，并收紧了联网授权、听写确认和本机学习的检查。版本号沿用 0.5.23，复现行为时请同时记录 Git 提交号。

## 先在独立窗口试用

需要 macOS 14 或更高版本，以及包含 Swift 和 C++20 编译器的 Xcode 或 Command Line Tools。在仓库根目录执行以下命令。

```sh
./build.sh test
./build.sh app
open dist/YanYu.app
```

应用在 `dist` 目录下以预览模式运行。预览不会注册为系统输入源。代码仓库已包含日常构建所需的词表，构建时无需 API 密钥或下载语言模型。构建产物只针对本机架构，使用本地临时签名，未经 Apple 公证。

## 安装为输入法

1. 在 Finder 中选择「前往文件夹」，输入 `~/Library/Input Methods/`。目录不存在时，在用户资源库下创建 `Input Methods` 文件夹。
2. 退出预览，将 `dist/YanYu.app` 复制到该目录。如果已经安装过同名版本，先切换到 ABC，备份旧版本，避免保留多份同标识的输入法。
3. 打开「系统设置 → 键盘 → 文本输入 → 编辑」，在简体中文输入源中添加「砚语」。若暂未出现，注销并重新登录后再检查。
4. 从输入法菜单选中砚语，在普通文本框里输入 `nihao` 再按空格。建议保留 ABC 和系统拼音备用。

短按 Caps Lock 的语言切换由 macOS 管理。此版本在部分环境下可能无法用 Caps Lock 切回 ABC，可用菜单栏直接选择输入源。砚语没有额外的键盘监听常驻程序。

## 常用操作

| 目标 | 操作 |
|---|---|
| 选择候选 | 空格确认当前候选，数字键选择对应候选。连续英文输入时空格也可用于分词。 |
| 查看更多 | 按 ↓ 展开候选栏，使用上下方向键浏览。 |
| 接受下一句 | 出现建议后按 Tab。 |
| 手动请求 AI | 有待选拼音或听写草稿时按 Control + J。 |
| 长篇语义输入 | 无待选文字时按 Control + J 开始，再按一次停止。回到原输入框审阅，按空格或点击确认后写入。 |
| 取消 | Esc 取消当前操作，未确认的草稿可能丢失。 |

试着在「砚语设置 → 拼音输入」里添加自定义短语 `hys=会议室`。想先读代码，可以从下面的键盘路径入手，再修改短语解析或排序逻辑，用离线测试检查效果。

## GPT 与数据边界

默认不含任何密钥。在输入法菜单的「砚语设置」中填写自己的 OpenAI 项目密钥，按需打开选项。密钥由当前进程在内存中使用，重启后需重新填写。可用「关闭联网并清除密钥」退出联网模式。服务可用性取决于项目的模型权限和网络。请求按 API 用量计费。

| 功能 | 可能发送给 OpenAI 的内容 |
|---|---|
| 智能首选、简混拼校对 | 符合条件的拼音前缀、拼音串和术语。输入过程中可能请求多次，缩写也可能是英文标识符。 |
| 拼音参考前文 | 同一输入框中由砚语上屏、经筛选的最近最多 40 字。短拼音在停顿时可额外校对一次。 |
| 纠错学习 | 空格确认后可能再发送一次校对请求。学习结果只影响后续输入。 |
| 下一句联想 | 句末取当前会话最近最多 240 字作为上下文，切换焦点时清除。 |
| 听写、成稿和指令 | 主动开始录制的音频、字幕、术语、草稿，以及处理请求所需的会话片段。明确要求处理选区时可读取和发送选中文字。实时字幕、分段校对和成稿分别请求。 |

**长篇听写切换窗口后仍会继续录音并发送音频**，直至手动停止、取消或达到 30 分钟上限。说「逐字记录」可要求保留口述措辞，关闭 AI 成稿则保留转写。若关闭长篇模式，快速听写另有静音停录和自动上屏选项。

开启本机选词记忆或纠错学习后，短词、拼音、语境特征和错键统计可能以明文保存在 `~/Library/Application Support/YanYu/`。可在设置中分别清除。敏感信息过滤无法识别所有秘密，输入机密内容前请关闭联网和学习功能。反馈故障请使用合成样例，参阅 [安全报告指南](SECURITY.md)。

## 从源码了解一次输入

| 入口 | 可以观察什么 |
|---|---|
| [InputController.swift](Sources/InputController.swift) → [Session.swift](Sources/Session.swift) | 系统事件、焦点、待选文字和上屏时机 |
| [Composition.swift](Sources/Composition.swift) → [SentenceDecoder.swift](Sources/SentenceDecoder.swift) → [AdaptiveSearch.cpp](Sources/AdaptiveSearch.cpp) | 键序如何生成候选，简拼、混拼和错键如何参与搜索 |
| [PinyinForecast.swift](Sources/PinyinForecast.swift) · [TextAssist.swift](Sources/TextAssist.swift) | 预测与网络请求的边界、返回结果如何校验 |
| [CorrectionModel.swift](Sources/CorrectionModel.swift) · [CorrectionStore.swift](Sources/CorrectionStore.swift) | 如何学习纠错、限制存储和处理失败 |
| [Speech.swift](Sources/Speech.swift) · [LongVoice.swift](Sources/LongVoice.swift) | 音频分段、草稿修订、停录和确认 |
| [Tools/RebuildAdaptive.md](Tools/RebuildAdaptive.md) | 词表来源、压缩与重建步骤 |

```sh
./build.sh test               # 离线功能回归，语音使用测试数据
./build.sh extended --details # 逐题输出拼音候选排名
./build.sh bench              # 本地逐键耗时与命中率
./build.sh ui-check           # 在图形会话下检查界面
```

[样本与评分说明](Tests/Benchmark/README.md)记录了题目来源和评分规则。公开样本适用于回归检查，不能代表日常准确率或 GPT 联网效果。

## 许可与贡献

项目自有代码采用 [MIT 许可](LICENSE)。词典和派生数据分别适用原许可，包括 MIT、CC BY 4.0 和 CC BY-SA 4.0。修改、打包或再分发前请阅读 [数据来源与署名](NOTICE.md)，保留相应声明。欢迎提交可复现的改进，详见[贡献指南](CONTRIBUTING.md)。
