# SEUS Renewed v1.0.1 + Voxy 行级补丁包 — v1.2

这是针对光影包 `SEUS-Renewed-v1.0.1§b[Voxy支持版1.2]` 的独立补丁版本。

一个可执行 jar 补丁包：**jar 内不含 SEUS 源码，也不含目标 zip 的明文或混淆副本**。
它只保存行号编辑指令、新增行的 base64，以及 Voxy 适配自身新增的文件；
运行时读取用户本地的原版 `SEUS-Renewed-v1.0.1.zip`，校验 MD5 后重建目标包。

## 与仓库根目录版本的区别

仓库根目录是较早的 v1.0.1 基础版 + v1.1 overlay（`patch.txt` + `patch-v11.txt`）。
本目录 `v1.2/` 是**独立的一整套**：目标包是重新打包过的 v1.2（157 条目、全 DEFLATE、
Unix 风格 ZIP），补丁数据、Java 常量、`order.txt`/`meta.txt` 都与根目录版本不同，
因此单独存放，不共用根目录资源，避免互相破坏。

## 使用

1. 准备原版 `SEUS-Renewed-v1.0.1.zip`（MD5 `8faeb04d9953c9b10b0794acafc4c1aa`）。
2. 安装 Java 8 或更高版本。
3. 把原版 zip 与 `SEUS-Renewed-v1.0.1-Voxy-v1.2.jar` 放在同一目录，运行：

   ```bash
   java -jar SEUS-Renewed-v1.0.1-Voxy-v1.2.jar
   ```

4. 输出 `SEUS-Renewed-v1.0.1§b[Voxy支持版1.2].zip`，放进 `shaderpacks` 即可。

异常提示：缺原版 → `Shaderpack not found!`；MD5 不符 → `MD5 check failed, not the original SEUS-Renewed-v1.0.1 zip!`

## 本目录结构

- `src/voxy/patch/LinePatchMain.java` — Java 源码（Java 8 兼容，class major 52）
- `build.sh` — Git Bash / Windows 构建脚本
- `resources/patch.txt` — 行级编辑指令（13 个改动文件，208 处编辑）
- `resources/order.txt` — 目标 zip 条目顺序（157 条目）
- `resources/meta.txt` — 目标 zip 条目时间戳 / 属性 / 压缩方法 / version-made-by
- `resources/add/` — Voxy 适配新增的 20 个文件（无原版源码副本）
- `resources/META-INF/MANIFEST.MF` — jar 清单

## 本地构建

需要 JDK 8+ 与 `jar` 工具：

```bash
cd v1.2 && bash build.sh
```

构建产物为 `v1.2/SEUS-Renewed-v1.0.1-Voxy-v1.2.jar`。
由于 jar 打包时间戳不同，重建 jar 与发布 jar 的二进制 MD5 可能不一致，但 jar 内所有条目内容完全一致，
且运行时生成的目标包逐字节一致（MD5 `616fd39f4d5faa3390f47056afa46e2b`）。
发布 jar MD5：`e4747bb1b1f957cb399f49b5bd853662`。

## 合规说明

本目录只发布本适配补丁自身的改动指令与新增文件，不分发 SEUS Renewed 的源码、修改版或派生 shaderpack。
`resources/add/` 中的文件均已按 MD5 核对，不含任何原版 zip 内的源码副本；
使用者需自行持有合法取得的原版 zip，补丁包会校验其 MD5，确保只对该原版做增量重建。
