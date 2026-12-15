# SEUS Renewed v1.0.1 + Voxy 行级补丁包

一个可执行 jar 补丁包：**jar 内不含 SEUS 源码，也不含目标 zip 的明文或混淆副本**。
它只保存行号编辑指令、新增行的 base64，以及 Voxy 适配自身新增的文件；
运行时读取用户本地的原版 `SEUS-Renewed-v1.0.1.zip`，校验 MD5 后重建目标包。

当前 `resources/patch.txt` 是基础补丁，`resources/patch-v11.txt` 是 v1.1 增量覆盖；jar 运行时顺序应用两者，生成结果与 v1.1 目标包一致，同时保持 Java 8 兼容。

## 修复内容

- 远处 LOD 屏幕空间阴影不再泄漏进 vanilla 区块
- LOD 阴影按材质分级，与原版深浅一致（地形 0.9 / 草 0.4 / 叶 0.5）
- 冰面云反射走 fresnel 路径，不再贴到水下方块顶面
- LOD / vanilla 三份世界文件的 varying 声明对齐
- 零视觉变化的性能优化
- Atmospheric Density 选项下限加入 0
- v1.1：LOD 天光/水体吸收色调整、LOD 水域双层深度与边界过渡、植被/水体阴影 march 参数对齐

## 使用

1. 准备原版 `SEUS-Renewed-v1.0.1.zip`（MD5 `8faeb04d9953c9b10b0794acafc4c1aa`）。
2. 安装 Java 8 或更高版本。
3. 把原版 zip 与 `SEUS-Renewed-v1.0.1-Voxy.jar` 放在同一目录，运行：

   ```bash
   java -jar SEUS-Renewed-v1.0.1-Voxy.jar
   ```

4. 输出 `SEUS-Renewed-v1.0.1§b[Voxy支持版].zip`，放进 `shaderpacks` 即可。

异常提示：缺原版 → `Shaderpack not found!`；MD5 不符 → `MD5 check failed, not original SEUS Renewed file!`

## 仓库结构

- `src/voxy/patch/LinePatchMain.java` — 唯一 Java 源码（保持 Java 8 兼容；v1.1 提供的 jar 为 Java 21 编译，功能等价但二进制不同）
- `build.sh` — Git Bash / Windows 下的构建脚本
- `resources/patch.txt` — 基础行号编辑指令（FILE / EDIT / ENDFILE / ADD）
- `resources/patch-v11.txt` — v1.1 增量覆盖（仅记录基础包到 v1.1 的差异）
- `resources/order.txt` — 目标 zip 条目顺序
- `resources/meta.txt` — 目标 zip 条目时间戳与属性
- `resources/add/` — Voxy 适配新增的文件

## 本地构建

需要 JDK 8+ 与 `jar` 工具：

```bash
bash build.sh
```

构建产物为当前目录下的 `SEUS-Renewed-v1.0.1-Voxy.jar`。
在 Git Bash 中脚本会用 `cygpath -w` 把路径转换为 Windows 版 javac/jar 可识别的格式。

## 合规说明

本仓库只发布本适配补丁自身的改动指令与新增文件，不分发 SEUS Renewed 的源码、修改版或派生 shaderpack。
使用者需自行持有合法取得的原版 zip；补丁包会校验其 MD5，确保只对该原版做增量重建。


---

## v1.2 独立补丁

`v1.2/` 目录是针对 `SEUS-Renewed-v1.0.1§b[Voxy支持版1.2]` 的**独立补丁版本**，
与根目录的 v1.0.1/v1.1 补丁不是同一套数据，单独存放、互不覆盖。

- 使用与构建说明见 [`v1.2/README.md`](v1.2/README.md)
- 源码：`v1.2/src/voxy/patch/LinePatchMain.java`
- 构建：在 `v1.2/` 目录运行 `bash build.sh`
- 发布 jar：`SEUS-Renewed-v1.0.1-Voxy-v1.2.jar`（输出目标包为 v1.2）
