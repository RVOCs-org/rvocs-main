# Quickstart

三种情况最常见：**Tenstorrent** 上手（本文主线）、**AMD ROCm** 上手、以及只想确认环境是否就绪。
无论哪种，先跑一次自检，它能省掉大部分「编译到一半才失败」的时间。

---

## 0. 前置条件

| 项 | 要求 |
| --- | --- |
| 主机 | Linux（riscv64 / x86_64）；Windows 请用 WSL |
| 仓库 | 克隆 `rvocs-main` 即可，厂商仓库用 `--clone` 按需获取 |
| 权限 | 构建与部署需要 docker；安装驱动需要 sudo |
| 网络 | 国内环境用 `--proxy cn`（默认 `auto` 会自行探测） |

```bash
git clone https://github.com/RVOCs-org/rvocs-main.git
cd rvocs-main
chmod +x rvocs.sh scripts/actions/*.sh     # 若克隆后丢了可执行位
./rvocs.sh --clone                         # 把两个厂商仓库 clone 到同级目录
```

只需要某个厂商时：`./rvocs.sh --target therock --clone`。已有副本用环境变量指过去：

```bash
RVOCS_SIBLINGS_DIR=/opt/stacks ./rvocs.sh --target tt-stack --clone
RVOCS_TENSTORRENT_DIR=/data/tenstorrent ./rvocs.sh --target tt-stack --build
```

---

## 1. 先自检

```bash
./rvocs.sh --doctor
```

它检查平台与 glibc、工具链与 docker、磁盘与内存、子仓库、加速卡与设备节点、网络与镜像源，
按 `PASS / WARN / FAIL` 分级给出**下一步该敲的命令**。

| 结果 | 含义 | 处置 |
| --- | --- | --- |
| `[PASS]` | 满足 | 继续 |
| `[WARN]` | 该场景才需要，或可降级 | 按提示判断；无卡机器上设备项 WARN 属正常 |
| `[FAIL] (blocking)` | 阻塞 | 必须先修 |
| `[FAIL] (non-blocking)` | 只影响某一个栈 | 如 riscv64 内核过低只影响 `therock`，其它路径可用 |

诊断范围按加速器自动限定：一台机器一种加速器，裸跑 `--doctor` 时按硬件（lspci / 设备节点）
推断——AMD 机器不会列 Tenstorrent 的项，反之亦然；想看全部用 `--target all`，只查某个栈
用 `--target <t> --doctor`。

常见 quirk 见 [QUIRKS.md](QUIRKS.md)。

### 1.1 一键补齐环境

自检之后不想逐条装，直接：

```bash
./rvocs.sh --prepare --mode deploy    # docker + 工具 + 内核补丁 + 设备权限（跑已发布镜像）
./rvocs.sh --prepare --mode source    # 上面 + 完整构建工具链（要自己 build 镜像）
```

它把 docker、必备工具、构建工具链、rvocs-kernel 内核补丁（AMD）、设备权限一次性装好，
重复执行无害（已满足的自动跳过）。装完 AMD 内核补丁需要重启才生效。分层与细节见
[CLI.md](CLI.md) §10。

---

## 2. Tenstorrent 上手

### 2.1 宿主机：驱动与工具

```bash
./rvocs.sh --target tt-host --arch riscv --install
```

一次装好四样东西：内核驱动（提供 `/dev/tenstorrent`）、`tt-smi` / `tt-flash` / `tt-topology`、
1G hugepages（开机持久）、udev 规则。默认从 `RELEASES.list` 里最新版本的 `.deb` 安装；
没有现成交付包时回退到本地构建。

安装末尾会对 n300 执行固件升级（`firmware.n300`，当前 `19.17.1`）；不想刷用
`TT_DEPS_SKIP_FLASH=1 ./rvocs.sh ... --install`。

### 2.2 推理镜像

```bash
./rvocs.sh --list-releases                            # 看已发布产物
./rvocs.sh --target tt-stack --arch riscv --download # 拉最新版本
./rvocs.sh --target tt-stack --arch riscv --build    # 源码构建首次：riscv64 约 2–4 h，x86_64 约 5–6 h
```

构建可用 `--stage` 分段：

```bash
./rvocs.sh --target tt-stack --arch riscv --build --stage prep   # 只准备可编辑的源码
./rvocs.sh --target tt-stack --arch riscv --build --stage image  # 改完再出镜像
./rvocs.sh --target tt-stack --arch riscv --build -- --no-sfpi-prebuilt
```

### 2.3 起服务

`--deploy` 暂未开放，用 `docker run` 启动。最短示例（x86_64，在线拉取权重）：

```bash
docker run -d --name tt-vllm --ipc host \
  --device /dev/tenstorrent:/dev/tenstorrent \
  --mount type=bind,src=/dev/hugepages-1G,dst=/dev/hugepages-1G \
  --volume tt-cache:/home/container_app_user/cache_root \
  -p 8000:8000 rvocs-vllm-tt-amd64:v0.1.0 \
  --model Qwen/Qwen3-8B --tt-device n300
```

默认模型 `Qwen3-8B`、端口 `8000`、设备 `n300`；服务是 OpenAI 兼容接口（`http://127.0.0.1:8000/v1`）。
riscv64 主机把镜像换成 `rvocs-vllm-tt-riscv64:v0.1.0`。

离线部署（标准 HF cache、`HF_HUB_OFFLINE`、`--env-file`、鉴权、参数逐条说明、故障排查）
见 [DEPLOY.md](DEPLOY.md)。

### 2.4 验收点

| 层 | 检查 |
| --- | --- |
| 宿主机 | `tt-smi` 能读卡；`/dev/hugepages-1G` 已挂载；重启后驱动自动加载 |
| 镜像 | 交叉工具链可执行；镜像内验收由子仓库构建的 `--stage verify` 完成 |
| 服务 | `/v1/models` 有返回；一次对话请求能正常出 token |

---

## 3. 其它加速器

AMD ROCm，target 为 `therock`（别名 `amd`）。**两种架构的获取与部署方式不同**：

#### x86_64：AMD 官方 ROCm 镜像改名版（不源码构建）

```bash
# 前置：宿主已加载 amdgpu/amdkfd 并提供 /dev/kfd、/dev/dri；未就绪先自检/补齐
./rvocs.sh --doctor
./rvocs.sh --prepare --mode deploy

# 拉取已改名发布的 AMD 官方镜像
./rvocs.sh --target therock --arch x86 --download
#   -> rvocs-vllm-rocm10.0.0-r9700-amd64:vllm0.27.0

# 启动 vLLM 服务（容器默认 root，无需 --group-add；模型目录按实际路径替换）
docker run -d --name rvocs-vllm --network=host --ipc=host \
  --device=/dev/kfd --device=/dev/dri \
  --security-opt seccomp=unconfined \
  -v /models:/models:ro \
  rvocs-vllm-rocm10.0.0-r9700-amd64:vllm0.27.0 \
  vllm serve /models/<model> --host 0.0.0.0 --port 8000

# 验收
curl -sf http://127.0.0.1:8000/v1/models | head
docker logs --tail 50 rvocs-vllm
```

也可用 `sleep infinity` 常驻容器再 `docker exec` 进入手动启动 `vllm serve ...`。
`--build` 在 x86_64 上会被明确拒绝（publish-only，说明见 `RELEASENOTES.md` v1.1.0 §2.1）。

#### riscv64：源码全栈构建（约 20 小时以上），也可下载已发布镜像

```bash
./rvocs.sh --target therock --arch riscv --download   # 已发布 v0.2.2
./rvocs.sh --target therock --arch riscv --build
```

启动同样暂未开放 `--deploy`，按 `rvocs-hcs-amd` README 或 `RELEASENOTES.md` 的 `docker run` 示例操作。
`tt-stack` 的 x86_64 默认源码构建，首次约 5–6 小时。支持的栈与加速器见 `./rvocs.sh --list-targets`。

---

## 4. 查看版本与产物

```bash
./rvocs.sh --version                  # 版本快照：子仓库 pin + 实时 git 状态
./rvocs.sh --target therock --version # 额外显示 AMD 框架组件版本
./rvocs.sh --list-releases            # 已发布镜像 tag 与 .deb 全名
```

只读动作不触发构建；厂商仓库缺失也不会自动联网，先用 `--clone`。

---

## 5. 卸载与重装

```bash
# 重装同版本（改配置、排障后重跑 postinst；同版本会自动 --reinstall）
./rvocs.sh --target tt-host --arch x86 --install

# 只下载最新 .deb，不安装
./rvocs.sh --target tt-host --arch x86 --download

# 卸载系统状态（驱动/工具/大页/udev），保留 dpkg 注册与 /opt/tt-deps
sudo /opt/tt-deps/uninstall.sh

# 彻底卸载（连 /etc/tenstorrent 配置与 dpkg 注册一起清掉）
sudo /opt/tt-deps/uninstall.sh --purge
sudo apt purge tt-deps

# 镜像与工作区
docker image rm <tag> && docker builder prune
rm -rf work/                                             # 不影响子仓库源码
```

未 `--purge` 时，同版本重装必须用 `--reinstall`（或 `./rvocs.sh ... --install`），
否则 apt 会提示 “already the newest version”。安装默认对 n300 刷固件，
不想刷用 `TT_DEPS_SKIP_FLASH=1`。
