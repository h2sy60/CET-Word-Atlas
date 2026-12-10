# NOTICE

本仓库包含三部分内容，许可不同：

1. **应用代码**（Swift 源码、工程文件、脚本、CI 配置）
   MIT License，见 [LICENSE](LICENSE)。

2. **word-atlas 数据**（词条释义、例句、搭配、词族、提示，以及运行时
   在线加载的插画与录音）
   来源：https://github.com/designfuchen/word-atlas
   许可：CC BY 4.0（https://creativecommons.org/licenses/by/4.0/）
   署名：Word Atlas contributors（词光）

3. **CETVocabulary 数据**（四六级词表、等级标记、词频、分类，
   以及未匹配词条的释义 / 音标 / 例句）
   来源：https://github.com/exam-data/CETVocabulary
   许可：CC BY-NC-SA 4.0
   （https://creativecommons.org/licenses/by-nc-sa/4.0/）
   要求：署名、非商业使用、相同方式共享。

`CETWordAtlas/Resources/cet-words.json` 由 `scripts/build_data.py`
合并上述两份数据生成，是衍生数据文件；再分发时请同时遵守
CC BY 4.0 与 CC BY-NC-SA 4.0，并保留本文件中的署名。
