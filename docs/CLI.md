# rvocs.sh 命令参考

`rvocs.sh` 是编排层的唯一入口：解析参数、检查前置条件、把动作分发给厂商仓库。它自己不实现任何构建逻辑。

```bash
./rvocs.sh [动作] [--target 目标] [--arch 架构] [选项] [-- 透传参数]
```

---

## 1. 动作（互斥，选一个）

| 动作 | 说明 | 需要 `--target` |
|---|---|---|
| `--version` | 版本与上游组件 pin；不带 `--target` 时只显示 rvocs-main | 否 |
| `--list-releases` | 打印 `RELEASES.list` 中已发布的产物（镜像 tag / `.deb` 全名）：按 target 分组，每个 target 内按架构（riscv64 / x86_64）分组并输出 `ARCH` 列；各架构组内从新到旧，每个架构最新版本标 `latest` | 否（可用 `--target` 过滤） |
| `--clone` | 把厂商仓库 clone 到同级目录；不带 `--target` 时 clone 全部 | 否 |
| `--doctor` | 环境自检：OS / 内核 / 磁盘 / 设备节点 / **依赖包状态**（`tt-deps`、`rvocs-kernel` 补丁与当前内核模块）/ 已知 quirk + 下一步命令；范围按 `--target` 限定（裸跑时按硬件自动推断，AMD 机器不列 Tenstorrent 项、反之亦然；`--target all` 查全部） | 否 |
| `--install` | 安装宿主机依赖（tt-kmd / tt-smi / 1G 大页 / udev） | 是 |
| `--prepare` | 一键安装环境前置（docker + 工具链 + rvocs-kernel 内核补丁 + 设备权限） | 否（`--target` 仅偏置加速器分支） |
| `--download [tag]` | 下载 `RELEASES.list` 中最新版本的产物；给 tag 时直接拉该镜像（镜像架构须与宿主一致） | 给 tag 时不需要 |
| `--build` | 从源码构建镜像或交付包（`therock` 的 x86_64 为 publish-only，会被拒绝并提示 `--download`） | 是 |
| `--list-targets` | target × 动作 × 架构能力矩阵 | 否 |
| `--list-combos` | 打印各厂商仓库声明的**可构建平台组合**：ARCH / BUILDER / IMAGE_OS / COMBO / SUPPORTED_BASELINES（该平台适配的基线列表），用法提示只打印一次；数据来自厂商仓库 `scripts/build.sh --list-combos`，main 不维护第二份表；可配合 `--baseline <id>` 过滤 | 否（可用 `--target` 过滤） |
| `--list-baselines` | 打印各厂商仓库声明的**软件基线**（id / therock / rocm / torch / triton / vllm / arches / 说明）；数据来自厂商 `scripts/build.sh --list-baselines` | 否（可用 `--target` 过滤） |

> `--verify` 已不作为对外动作开放；验收由子仓库构建流程内部的 `--stage verify` 完成。

---

## 2. Target 与架构

| target | 别名 | 仓库 / 部件 |
|---|---|---|
| `rvocs` | `main`、`self` | 本仓库 |
| `tt-host` | `host` | `rvocs-hcs-tenstorrent/host` |
| `tt-stack` | `stack` | `rvocs-hcs-tenstorrent/stack` |
| `tt` | `tenstorrent` | 整个 Tenstorrent 仓库 = `tt-host` + `tt-stack`；**仅聚合类动作**（`--doctor` / `--prepare` / `--version` / `--list-releases` / `--clone`） |
| `therock` | `amd`、`rocm` | `rvocs-hcs-amd` |
| `all` | — | 全部 |

`--target` 支持 `a/b`、`a,b`。`--arch` 取 `x86` / `riscv` / `host`；`--install` / `--build` / `--download` 的目标架构必须与宿主一致（不做交叉构建/跨架构拉取，非宿主架构会直接拒绝）；`--list-releases` 的 `--arch` 不影响输出（始终按 target + 架构列出全部产物）。
`--install` / `--build` / `--download` 是对**单个部件**的操作，用 `tt` 会被拒绝并提示改用 `tt-host`（宿主依赖）或 `tt-stack`（镜像）。

---

## 3. 选项

| 选项 | 默认 | 说明 |
|---|---|---|
| `--target <t>` | 见动作表 | 目标；`install` / `build` 必须显式给出（`--deploy` 暂未开放） |
| `--arch <a>` | `host` | 目标架构（`x86` / `riscv` / `host`）；`install` / `build` / `download` 须与宿主一致（`--list-releases` 除外） |
| `--distro <id>` | 自动检测宿主发行版 | 构建环境 profile 的**显式覆盖**（如 `ubuntu-26.04`、`fedora-45`）。默认不传：`--build` 通过 `/etc/os-release` 自动检测宿主 distro 并由厂商解析平台组合；仅在需要覆盖时传入。按厂商仓库的组合注册表校验后透传（当前仅 `therock` 支持该维度） |
| `--baseline <id>` | 厂商默认基线 | 软件基线（如 `therock-10.0-torch2.12-triton3.8-vllm0.27`）；按厂商基线表校验后透传给 `--build`/`--doctor`/`--version` 等（当前仅 `therock` 支持该维度）；非法或与 arch 不兼容时提前报错并列出可用 baseline |
| `--engine <e>` | `vllm` | 推理引擎；目前只实现 `vllm`，`llamacpp` / `sglang` 属规划，传入会明确报错 |
| `--stage <s>` | 子仓库默认 | 透传给子仓库构建（如 `image` / `prep`） |
| `--proxy cn\|direct\|auto` | `auto` | 网络模式 |
| `--workdir <dir>` | `./work` | 日志与下载产物 |
| `--mode deploy\|source` | `deploy` | `--prepare` 的范围：`deploy`（跑已发布镜像）/ `source`（额外装构建工具链） |
| `--only <layer>` | — | 只跑 `--prepare` 的某一层（`base` / `container` / `toolchain` / `accelerator` / `device-access`） |
| `-q, --quiet` | 不显示 | 抑制开头的上下文 banner（等价于 `RVOCS_BANNER=0`）；默认 banner 只在 `build` / `prepare` / `install` 等长耗时改状态动作显示，列表/`version`/`doctor`/`clone`/`download` 不再打印冗长的上下文块；`RVOCS_BANNER=1` 可强制任何动作显示 banner |
| `-h, --help` | — | 显示帮助 |
| `-- <args...>` | — | 原样透传给子仓库构建脚本 |

**暂未开放**：`--deploy`（部署路径还在完善，镜像请按 [DEPLOY.md](DEPLOY.md) 的 `docker run` 示例启动）。

**已移除的选项**：`--status`、`--verify`、`--bom`、`--sync`、`--dry-run`、`--yes` / `-y`、`--no-clone`。有副作用的动作（`--install`）直接执行；仓库获取统一走 `--clone`。

---

## 4. 已发布产物：`RELEASES.list`

仓库根目录的 `RELEASES.list` 是产物清单的**唯一来源**，`--list-releases`、`--download`（以及内部的 deploy helper）都读它。

格式（空白分隔，一行一个产物）：

```
<target>    <version>    <artifact>    <digest>
```

`<digest>` 是产物的 sha256（带 `sha256:` 前缀）：`.deb` 是文件哈希；镜像是 registry
manifest digest（即 `docker image inspect --format '{{json .RepoDigests}}'` 里记录的值）。
`--download` 下载完成后会校验，不匹配则报错（**文件保留在本地**，便于排查是资产被替换还是清单过期）；
该列留空则跳过校验。

digest 可用仓库内的工具计算，不必手算：

```bash
./scripts/tools/digest.sh dist/rvocs-tt-deps_0.1.0_amd64.deb      # -> sha256:...
./scripts/tools/digest.sh rvocs-vllm-tt-amd64:v0.1.0             # 本地镜像或查 registry
./scripts/tools/digest.sh --row tt-stack v0.1.0 rvocs-vllm-tt-amd64:v0.1.0   # 直接输出整行
```

**按 target 与宿主架构两级分区**：

- 一级用 `# ===== <target> =====` 分出 `tt-host` / `tt-stack` / `therock` 三块；
- 每块内部再用 `# ---- <arch> ----` 分出 `riscv64`、`x86_64`（产物名里是
  `amd64`）两小段；
- 一行产物写进它所属 target 的、对应架构的小段；某个组合没有产物就留一行注释
  说明（例如某 target/架构组合暂无产物）。x86_64 的 therock 是 AMD 官方镜像改名版，
  只下载不构建。

**每个 (target, 架构) 小段内部，新版本写在上面**。

- `<artifact>`：完整 `.deb` 文件名，或完整 docker tag（短名，不带 registry 前缀）；
- 镜像从 `<RVOCS_REGISTRY>/<artifact>` 拉取；`.deb` 从
  `<RVOCS_TT_HOST_RELEASES_PAGE>/download/<version>/<artifact>` 下载；
- `--download` 取「该 target 在目标架构小段里的第一行」，因此各
  target、各架构都能独立发版，互不牵连；
- 新增一个版本：在对应 target + 架构小段的**顶部**插入一行即可，无需改脚本；
  新增 target 或架构则加一段注释 + 若干行。

```bash
./rvocs.sh --list-releases                  # 全部 target
./rvocs.sh --target amd --list-releases    # 只看 AMD
./rvocs.sh --target tenstorrent --list-releases
./rvocs.sh --target tt-host --arch riscv --download   # 下载最新 v0.1.0 的 riscv64 .deb
./rvocs.sh --target tt-stack --arch x86 --download   # 拉最新 v0.1.0 的 amd64 镜像
./rvocs.sh --target therock --arch x86 --download    # AMD 官方 ROCm 镜像改名版（amd64）
./rvocs.sh --download rvocs-vllm-tt-amd64:v0.1.0     # 显式指定一个 tag
```

`--download` 拉镜像后自动打成本地短名，并删除带 registry 前缀的 tag，`docker images` 里只出现一条。

跨架构操作会被拒绝：`--arch` 必须与宿主一致（x86_64 宿主用 `x86`，riscv64 宿主用 `riscv`），显式 `--download <tag>` 也会校验镜像架构；`--list-releases` 不受此限。

---

## 5. 获取子仓库：`--clone`

子仓库不会被任何动作隐式 clone。缺仓库时错误信息会直接给出 `--clone` 命令：

```bash
./rvocs.sh --clone                          # clone 两个厂商仓库
./rvocs.sh --target therock --clone          # 只 clone AMD
./rvocs.sh --target tt-host --clone          # tt-host 与 tt-stack 共用同一仓库，只 clone 一次
```

clone 分支默认 `main`，找不到时依次回退 `master`、远端默认分支；可用 `RVOCS_BRANCH` 覆盖。clone 先落到临时目录，成功后再移动到位，**不会破坏已有目录**。

已有副本可用 `RVOCS_SIBLINGS_DIR`、`RVOCS_TT_HOST_DIR`、`RVOCS_TT_STACK_DIR`、`RVOCS_THEROCK_DIR` 指向。

---

## 6. `--version` 输出

| target | 显示内容 |
|---|---|
| `rvocs` | 本仓库版本、baseline、git 状态 |
| `tt-host` | 仓库版本 + `sources` 组件 pin + 交付包路径 |
| `tt-stack` | 仓库版本 + `upstream` 组件 pin |
| `therock` | 仓库版本 + ROCm release + `upstream` pin + **框架组件版本**（`config/sources.sh` 的 pin + `manifest.yaml` 的 `framework_versions`） |

AMD 栈的 pytorch / triton / torchvision / vllm **pin 来自 `rvocs-hcs-amd/config/sources.sh`**，对应的可读版本号来自该仓库 `manifest.yaml` 的 `framework_versions`；RCCL·NCCL 随 TheRock 提供，版本取 `release.rocm_version`。rvocs-main 不再保存这些数值，改基线时只改厂商仓库。

版本信息**不再显示** `image` / `local image`；镜像名请查 `--list-releases`。

---

## 7. 环境变量

| 变量 | 作用 |
|---|---|
| `RVOCS_SIBLINGS_DIR` | 子仓库父目录（默认 `rvocs-main/..`） |
| `RVOCS_TT_HOST_DIR` / `RVOCS_TT_STACK_DIR` / `RVOCS_THEROCK_DIR` | 直接指定仓库路径 |
| `RVOCS_URL` / `RVOCS_TENSTORRENT_URL` / `RVOCS_THEROCK_URL` | 覆盖 clone 远端 |
| `RVOCS_BRANCH` | clone 分支，默认 `main`；回退顺序 `main` → `master` → 远端默认 |
| `RVOCS_ENGINE` | 推理引擎，默认 `vllm` |
| `RVOCS_REGISTRY` | 已发布镜像的 registry 前缀 |
| `RVOCS_TT_HOST_REPO_SLUG` / `RVOCS_TT_HOST_RELEASES_PAGE` | tt-host 交付包的 GitHub Releases 位置 |
| `RVOCS_KERNEL_BASE_URL` | rvocs-kernel apt 源地址（默认 GitHub Pages；内网机器可指向镜像） |
| `RVOCS_KERNEL_SUITE` / `RVOCS_KERNEL_COMPONENT` | apt suite / component（默认 `stable` / `main`） |
| `RVOCS_DOCKER_MIRRORS` | Docker Hub 不可达时写入 `/etc/docker/daemon.json` 的 registry mirrors（默认含国内可用源；置空禁用） |
| `RVOCS_MIN_KERNEL_RISCV64` | riscv64 内核下限，默认 `7.0.0-31-generic` |
| `GH_PROXY=1` | `baseline.sh` 解析远端 ref 时走 gh-proxy |
| `TT_DEPLOY_MODEL` / `TT_DEPLOY_DEVICE` / `TT_CACHE_VOLUME` / `DEPLOY_PORT` | Tenstorrent 部署参数 |
| `AMDG_DEPLOY_MODEL` / `AMDG_MODELS_DIR` / `AMDG_CONTAINER_NAME` | AMD 部署参数 |
| `AMDG_GPU_ID` / `AMDG_ROCM_VERSION` | AMD 镜像名与构建目标 |

---

## 8. 日志与退出码

| 类型 | 日志 |
|---|---|
| 只读动作（version / doctor / list-releases / clone / list-targets） | `work/logs/rvocs.log` |
| 构建类动作（install / download / build / deploy） | `work/logs/build.log` |
| `--prepare` | `work/logs/prepare.log` |

退出码：`0` 成功；`1` 参数错误、前置校验失败、`--doctor` 有阻塞 FAIL 或子仓库动作失败。`--doctor` 的 FAIL 分 blocking / non-blocking 两类，后者（如 riscv64 内核过低）只影响 `--target therock`，不阻塞其它路径。

---

## 9. 安装、重装与卸载（tt-host）

`--install` 取 `RELEASES.list` 里该架构的最新 `.deb`（没有现成产物时回退本地构建），
下载到 `work/packages` 后调用 apt：

| 场景 | 命令 | 行为 |
|---|---|---|
| 全新安装 | `./rvocs.sh --target tt-host --arch x86 --install` | `apt-get install ./rvocs-tt-deps_<ver>_<arch>.deb` |
| 同版本重装 | 同上 | 检测到已安装同版本 → `apt-get install --reinstall`，postinst 重新执行 |
| 只下载 | `./rvocs.sh --target tt-host --arch x86 --download` | 落到 `work/packages/`，校验 digest，不安装 |
| 升级 | 先 `--download` 新版本，再 `--install`；或 `sudo apt install ./newer.deb` | dpkg 执行旧版 prerm → 新版 postinst |
| 跳过固件刷写 | `TT_DEPS_SKIP_FLASH=1 ./rvocs.sh ... --install` | postinst 透传 `--skip-flash` |

卸载在**目标机**上执行（`rvocs.sh` 不提供卸载动作）：

```bash
sudo /opt/tt-deps/uninstall.sh          # 只卸系统状态，保留 dpkg 注册与 /opt/tt-deps
sudo /opt/tt-deps/uninstall.sh --purge  # 彻底卸载：/etc/tenstorrent + dpkg -r
sudo apt purge tt-deps                  # 或直接走 apt（prerm 会调用 uninstall.sh）
```

`uninstall.sh` 之后同版本重新安装必须用 `--reinstall`（或先 `--purge` 再普通安装），
否则 apt 会提示 “already the newest version”；`--install` 已内置该判断。
安装/重装默认对 n300 刷 `firmware.n300`（当前 `19.17.1`），`--skip-flash` / `TT_DEPS_SKIP_FLASH=1` 可跳过。

---

## 10. 环境预配置：`--prepare`

`--prepare` 是 `--doctor` 的"修复"侧：`--doctor` 只读报告缺什么，`--prepare` 把缺的一把装好。二者共用同一份前置条件事实源（`config/prereqs.sh`），不会出现"doctor 说缺 X、prepare 却不装 X"。

```bash
./rvocs.sh --prepare --mode deploy    # 最小前置：docker + 工具 + 内核补丁 + 设备权限
./rvocs.sh --prepare --mode source    # 上面 + 完整构建工具链（要自己 build 镜像时）
./rvocs.sh --prepare --only toolchain # 只补某一层
```

分层（`mode=source` 包含全部，`mode=deploy` 跳过 `toolchain`）：

| 层 | 内容 |
| --- | --- |
| `base` | ca-certificates / curl / git / gnupg / zstd / wget / tar / sudo / python3 |
| `container` | docker engine + 守护进程 + 用户加入 docker 组 |
| `toolchain` | build-essential / gfortran / cmake / ninja-build / git-lfs / python3-venv / pip（riscv64 另补 patchelf） |
| `accelerator` | AMD：配置 rvocs-kernel apt 源并安装 `rvocs-kfd-p2p-follow`（装一次自动跟随）；Tenstorrent：委托 `tt-host --install` |
| `device-access` | render / video 用户组（AMD） |

行为要点：

- **幂等**：每层先检查，已满足就跳过，重复跑无害；
- **加速器分支选择**：`--target therock` 走 AMD 内核补丁、`--target tt-host`/`tt-stack` 走 Tenstorrent 驱动；不指定 `--target` 时按 `/dev/kfd`、`/dev/dri/renderD*`、`/dev/tenstorrent` 自动探测；
- **不隐式重启**：内核补丁装完只提示 `reboot required`（本平台严禁 `modprobe -r amdgpu`）；
- rvocs-kernel **不是 target**：它作为已发布的 apt 仓库被消费（`RVOCS_KERNEL_BASE_URL` 默认 GitHub Pages），不 clone、不编译。

---

## 11. 多维度构建：`--list-combos` / `--list-baselines` / `--distro` / `--baseline` 与厂商联动

厂商仓库（当前为 `rvocs-hcs-amd`）实现了正交维度模型（arch / 构建宿主 distro /
镜像 OS / 软件基线），并通过只读契约对外查询。参数采用**两段式选择**：
`--combo <platform-id> --baseline <baseline-id>`（platform 形如
`riscv64.fedora-45.ubuntu-26.04`；基线 id 形如
`therock-10.0-torch2.12-triton3.8-vllm0.27`）。

```bash
# 查看软件基线与版本矩阵
./rvocs.sh --list-baselines

# 查看可构建组合（platform × baseline）及 USAGE（main 聚合各厂商 --list-combos）
./rvocs.sh --list-combos
./rvocs.sh --list-combos --baseline therock-10.0-torch2.12-triton3.8-vllm0.27

# 默认不需要指定 --distro：主机为 Fedora 45 时自动检测为 fedora-45
./rvocs.sh --target therock --arch riscv --build

# 指定基线构建（未指定时使用厂商默认基线）
./rvocs.sh --target therock --arch riscv \
  --baseline therock-10.0-torch2.12-triton3.8-vllm0.27 --build

# 显式覆盖构建环境（例如在 Ubuntu 宿主上使用 Fedora 45 builder 容器）
./rvocs.sh --target therock --arch riscv --distro fedora-45 --build

# 只读查询某组维度的 plan / tag（实际由厂商 --show-plan 生成）
../rvocs-hcs-amd/scripts/build.sh --show-plan --arch riscv64 \
  --combo riscv64.fedora-45.ubuntu-26.04 \
  --baseline therock-10.0-torch2.12-triton3.8-vllm0.27 --print image-tag
```

联动规则：

- **单一事实源在厂商仓库**：`config/arch|distro|image|baseline/*.sh`、`config/combos.sh`；
  `--distro`/`--baseline` 在 main 侧只做转发前校验（调用厂商 plan / baseline 查询），
  非法值会列出厂商声明内容并报错；
- **宿主 distro 自动检测**：`--build` 不传 `--distro` 时由厂商按 `/etc/os-release`
  自动解析；main 在启动前做 `target_plan_preflight`，若当前宿主没有对应 profile/combo
  会提前失败并提示已检测到的宿主发行版、`--distro` 覆盖方式和新增 profile 指引，而不是
  等到厂商阶段深处才报错；
- **镜像 tag / workdir / plan-fp 不在 main 重复计算**：`image_tag_for therock` 优先查询
  厂商 `--show-plan --print image-tag`，不可用时才退回参考组合命名；
- **`--doctor`** 会显示构建宿主发行版/包家族（`deb`/`rpm`）与 `therock` 解析出的
  `combo/baseline/exec/tag`，并按包家族给出安装提示；`--version` 也展示解析出的 plan；
- **`--build` 日志** 会打印自动检测到的构建宿主 distro（或显式 override）、resolved plan
  （combo / baseline / exec）、基线版本矩阵和输出镜像 tag；
- **`--prepare`** 的加速器层按包家族分派：Debian 系配置 `rvocs-kernel` apt 源并安装
  follow 包（幂等同步 keyring/sources.list）；Fedora/RHEL 系目前明确跳过并提示使用
  inbox 驱动（RPM 通道尚未发布）；工具链层在 Fedora 45 上额外安装 `python3.14`/`gcc15`。

厂商维度的完整说明见 `rvocs-hcs-amd/docs/COMBOS.md`。
