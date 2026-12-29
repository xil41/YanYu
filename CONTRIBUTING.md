# 参与砚语 YanYu

砚语使用 Swift、C++ 和 macOS InputMethodKit。自有代码、测试和手工词条采用 [MIT 许可](LICENSE)。第三方词库和派生数据各有许可，详见 [数据来源与署名](NOTICE.md)。改动词表时，请保留上游署名，说明版本、校验值与改动，并按[重建说明](Tools/RebuildAdaptive.md)核对相关文件。

在项目根目录运行 `./build.sh test`。改动候选生成、排序或性能时，再运行 `./build.sh bench`。提交时说明问题、复现步骤、预期行为和实际测试结果。涉及上屏或焦点切换的改动，请注明验证过的应用。

只提交合成用例。不要上传真实输入记录、录音、个人词库、密钥或含私人内容的截图和日志。请另建回归用例，勿用[对照样本](Tests/Benchmark/README.md)训练、调参或补词。若发现安全问题，请参阅[安全报告指南](SECURITY.md)。
