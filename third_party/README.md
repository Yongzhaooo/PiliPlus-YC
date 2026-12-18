# third_party

`media_kit_video`（MIT）来自 bggRGjQaUbCoE/media-kit 的 `native` 分支（85f0a69e），只改了 `linux/`：

- 合入 media-kit/media-kit#1466（作者 freeKC）：Flutter 3.38 起视频输出会退回软件渲染，改为恢复硬件渲染。
- 恢复 media-kit/media-kit#1440 的 `MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME = 0`：避免等待目标呈现时刻而拖慢界面绘制。
- 画面尺寸变化和销毁时释放中转纹理。

上游合入后可删掉本目录，并在 `pubspec.yaml` 改回 git 依赖。
