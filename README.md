# 上岸计划 · CET Word Atlas

把单词变成画面，让复习有迹可循。

一款面向大学英语四级 / 六级 / 考研的 iOS 背词应用，参照开源项目
[词光 · Word Atlas](https://github.com/designfuchen/word-atlas) 的学习方式
（插画词卡、英美发音、例句、间隔复习、星图进度）重新实现：
全程 Swift 6 + SwiftUI，iOS 26 Liquid Glass（液态玻璃）设计，零第三方依赖。

## 功能

- **今日**：每日壁纸 + 每日一词、四级 / 六级词书切换、待复习与今日
  新词配额、已学进度环、已掌握数、连续学习天数、近 90 天热力图、
  成绩单分享图。
- **学习 / 复习**：插画词卡（图片内置）、英音 / 美音发音、点开显示
  释义 / 例句 / 搭配 / 词族 / 提示；四档评分（忘记 / 困难 / 记得 / 简单）
  带下次间隔预览，FSRS-6 间隔复习调度（本地实现的 FSRS-6 官方默认权重，
  学习步简化为单步 10 分钟）。
  队列为到期复习优先 + 每日新词配额，忘记的卡会在本轮稍后重现。
  三阶段流程（自评认识程度 → 选义 → 看中文想英文），左右滑看例句 /
  搭配词族；每组学完有拼写测试，错词回炉。高频 / 常用词有标记，
  可设置高频词优先学。
- **练习**：看义选词、听音选词、拼写输入、例句填空四种练习，计入当日统计。
- **随身听**：今日 / 待复习 / 生词本 / 已学分组连播，基础 / 进阶 /
  速刷 / 听写四种模式，支持锁屏控制与后台播放、循环播放。
- **快速刷词**：左右滑或点按认识 / 模糊 / 不认识快速过词，评分走 FSRS。
- **生词本**：词卡星标收藏、写个人助记笔记，生词可单独刷 / 听；
  支持粘贴单词列表自定义导入。词条详情分释义 / 例句 / 搭配·词族 /
  笔记四区，词族可点跳转。
- **词库**：英文 / 中文释义搜索，四级 / 六级新增 / 学习中 / 已掌握筛选，
  词条详情含发音与例句朗读、学习状态。
- **我的**：每日新词数、每组词数、高频优先、默认口音、目标记忆率、
  进度统计、导出 / 导入进度 JSON、重置进度、关于（作者 / 版本 /
  检测更新）。

进度只保存在本机（Application Support 下的 JSON），无需账号。
没有录音的词条用系统语音合成（en-GB / en-US）朗读兜底。

## 词库构成

| 词书 | 词数 |
| --- | --- |
| 四级核心 | 1993（四级按词频前约 2000） |
| 四级 | 4025 |
| 六级（含四级） | 5278（其中六级新增 1253） |
| 考研核心 | 3049（真题核心词） |
| 考研 | 5528（大纲完整词表） |

- 四六级词表以 [exam-data/CETVocabulary](https://github.com/exam-data/CETVocabulary)
  的《全国大学英语四、六级考试大纲（2016 年修订版）》5278 词为准；
  考研词表以 [exam-data/NETEMVocabulary](https://github.com/exam-data/NETEMVocabulary)
  的考研大纲词表（5528 词）与真题核心词（3049 词）为准，其中考研独有
  959 词单独存于 `ky-words.json`。
- 其中 4164 词（四级 3413、六级新增 751）与 word-atlas 词条匹配，
  复用其释义、例句、搭配、词族、提示，插画与英美录音在构建时下载并打包进应用，离线可用；
  未匹配的词条使用 CET 词表的释义、英式音标与例句，发音走系统合成。
- 学习顺序：先四级后六级新增，组内按 CEFR 等级、再按考试词频降序。
- 内置词库文件 `CETWordAtlas/Resources/cet-words.json`（约 4.1 MB）由
  `scripts/build_data.py` 生成，可重跑：

  ```bash
  # 默认假设两个源仓库克隆在本仓库同级目录：
  #   ../CETVocabulary/cet_full_list.json
  #   ../word-atlas-ref/data/word-atlas.json
  python3 scripts/build_data.py
  # 或显式指定路径
  python3 scripts/build_data.py --cet <cet_full_list.json> --atlas <word-atlas.json>
  ```

## 构建与 IPA

需要 iOS 26 / Xcode 26（Liquid Glass API）。

本地构建前先生成 App 图标（仓库不含二进制文件，图标由脚本程序化生成）：

```bash
python3 -m pip install pillow
python3 scripts/make_icon.py
open CETWordAtlas.xcodeproj
```

GitHub Actions：

- push 到 `main` 或手动触发 `ios-unsigned-ipa.yml`，在 macos-26 上用
  Xcode 26 未签名构建，产出 `CET-Word-Atlas-unsigned.ipa` 构件（保留 90 天）。
- 推 `v*` tag 触发 `release.yml`，把未签名 IPA 传到对应 Release。

IPA 未签名，安装需要自签工具（如 AltStore、SideStore 等）。

## 数据来源与许可

- 应用代码：MIT License，见 [LICENSE](LICENSE)。
- 词条内容、插画与录音：来自
  [designfuchen/word-atlas](https://github.com/designfuchen/word-atlas)，
  按 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 使用，
  署名 **Word Atlas contributors（词光）**。插画与录音通过该仓库的
  构建时由 `scripts/fetch_media.py` 下载打包进应用（仓库本身不含二进制
  素材）；插画、英美发音与例句朗读全部内置，零在线媒体。本地构建前先跑一遍该脚本。
- 四六级词表数据：来自
  [exam-data/CETVocabulary](https://github.com/exam-data/CETVocabulary)，
  按 [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/)
  使用：**非商业**、相同方式共享。内置的 `cet-words.json` 是两份数据的
  合并衍生文件。
- 考研词表数据：来自
  [exam-data/NETEMVocabulary](https://github.com/exam-data/NETEMVocabulary)，
  按 [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/)
  使用：**非商业**、相同方式共享。分发时请同时遵守各份许可并保留
  署名，详见 [NOTICE.md](NOTICE.md)。

释义与例句未经逐条人工审校，可能存在错误。本应用不是官方词表，
与四六级考试主办方无关，不承诺提分。

## 致谢

- [词光 · Word Atlas](https://github.com/designfuchen/word-atlas) ——
  学习方式、词条数据、插画与录音。
- [CETVocabulary](https://github.com/exam-data/CETVocabulary) ——
  四六级大纲词表与词频数据。
- [NETEMVocabulary](https://github.com/exam-data/NETEMVocabulary) ——
  考研大纲词表与真题核心词数据。
