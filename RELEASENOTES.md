# RVOCs 发布说明

## v1.1.0 · 2026-12-25

编排层 `rvocs-main` v1.1.0：新增一键宿主机前置 `--prepare`、`--doctor` 增强，并发布 x86_64 AMD ROCm 推理镜像；
同步各仓库 `-rc` 版本信息。

- `--prepare`：分层安装宿主机前置（base / container / toolchain / accelerator / device-access），
  支持 `--mode deploy|source` 与 `--only <layer>`；Docker Hub 不可达且未配置镜像源时自动写入
  `registry-mirrors`（`RVOCS_DOCKER_MIRRORS` 可覆盖或清空）；AMD 内核补丁走 `rvocs-kernel` 签名
  APT 仓库并自动跟随，Tenstorrent 委托 `tt-host --install`；
- `--doctor` 增强：按加速器自动限定检查范围（AMD / Tenstorrent 互不干扰，`--target` 可覆盖），
  新增依赖包状态检查（`tt-deps`、`rvocs-kernel` 补丁与当前内核模块解析）；
- `target` 语义：`tt` / `tenstorrent` 作为 Tenstorrent 整仓聚合别名（`tt-host + tt-stack`，
  适用于 doctor / prepare / version / list-releases / clone）；`--install` / `--build` / `--download`
  须显式指定部件；
- `therock` x86_64：发布 AMD 官方 ROCm 镜像改名版（`rvocs-vllm-rocm10.0.0-r9700-amd64:vllm0.27.0`），
  不做源码构建，`--build` 在 x86_64 上明确拒绝并提示 `--download`；
- 关联仓库（参考各仓库 `-rc` tag）：`rvocs-hcs-amd` `v0.3.0-rc`（内核 P2P 层迁移至 `rvocs-kernel`、
  仅构建 `gfx1201`、AMD 后端构建优化、CI/CD 与夜间构建、`docs/DEPLOY_THEROCK.md`）；
  `rvocs-kernel` `v0.1.0-2`（内核 P2P 补丁 APT 仓库）；`rvocs-hcs-tenstorrent` `v0.1.0`（tt-deps 与
  tt-stack 产物沿用）。

### 1. 产物总览

| # | 产物 | target | 平台 | 上游基线 |
|---|---|---|---|---|
| 1 | `rvocs-tt-deps_0.1.0_amd64.deb` | `tt-host` | x86_64 宿主机 | tt-kmd 2.11.0 / tt-umd 0.9.14（见 v1.0.1 · 2.1） |
| 2 | `rvocs-vllm-tt-amd64:v0.1.0` | `tt-stack` | x86_64 + Wormhole / Blackhole | TT-Metal v0.79.0-rc11（见 v1.0.1 · 2.2） |
| 3 | `rvocs-vllm-therock10.0-r9700-riscv64:v0.2.2` | `therock` | riscv64 + R9700（gfx1201） | ROCm 10.0.0（见 v1.0.1 · 2.3） |
| 4 | `rvocs-vllm-rocm10.0.0-r9700-amd64:vllm0.27.0` | `therock` | x86_64 + R9700（gfx1201） | AMD 官方 ROCm 10.0.0 镜像改名（见 2.1） |

- 行 1–3 为 v1.0.1 已发布产物（明细见 v1.0.1 章节），行 4 为 v1.1.0 新增产物；
- 镜像：`swr.cn-east-3.myhuaweicloud.com/cloud-mdgx/<artifact>`（华为云 SWR 公共命名空间）；
- `.deb`：GitHub Releases，`RVOCs-org/rvocs-hcs-tenstorrent` 的 `v0.1.0` 标签。

### 2. 产物明细

#### 2.1 `rvocs-vllm-rocm10.0.0-r9700-amd64:vllm0.27.0` — AMD ROCm 推理镜像（x86_64）

- 平台：x86_64 宿主 + Radeon AI PRO R9700（`gfx1201`）；
- 来源：AMD 官方发布的 ROCm 10.0.0 + vLLM 0.27.0 推理镜像（AMD 基于 vLLM 0.27.0 加补丁构建，组件版本口径按 vLLM 0.27.0），**改名为我们的命名发布**
  （本仓库不做源码构建，`--build` 在 x86_64 上会明确拒绝）；
- registry：`swr.cn-east-3.myhuaweicloud.com/cloud-mdgx/rvocs-vllm-rocm10.0.0-r9700-amd64:vllm0.27.0`；
- manifest digest：`sha256:b8a082f346d069376d35784250e38b23a043efe979408ae3a33d7c6b62ee3276`
  （`--download` 拉取后自动校验）。

```bash
./rvocs.sh --target therock --arch x86 --download
```

启动前确认：

- 宿主已加载 `amdgpu`/`amdkfd`（内核 >= 7.0.0-31-generic，见 `--doctor`）；
- 宿主机侧工具（如 `rocm-smi`）要求当前用户属于**宿主机**的 `render`/`video` 组
  （`./rvocs.sh --prepare` 会配置，改后重新登录生效）；`docker run` 本身只需 docker 权限，
  宿主机用户组不决定容器内的设备访问；
- 镜像默认以容器内 **root** 运行（`Config.User` 为空），启动命令不需要 `--group-add`。
  若自行加 `--user` 以非 root 运行，需按宿主设备节点的数字 GID 追加 `--group-add`
  （如 `--group-add "$(stat -c '%g' /dev/kfd)"`）；官方镜像 `/etc/group` 没有 `render` 组，
  写 `--group-add render` 会报 `Unable to find group render: no matching entries in group file`。

注意该镜像 `Entrypoint` 为空、`Cmd` 为 `/bin/bash`：`docker run -d` 若不跟命令，容器会立刻退出
（`Exited (0)`），与 GPU/组权限无关。镜像 `PATH` 已包含 `/opt/python/bin`。

```bash
# 直接起 vLLM 服务
docker run -d --name rvocs-vllm --network=host --ipc=host \
  --device=/dev/kfd --device=/dev/dri \
  --security-opt seccomp=unconfined -v /models:/models:ro \
  rvocs-vllm-rocm10.0.0-r9700-amd64:vllm0.27.0 \
  vllm serve /models/<model> --host 0.0.0.0 --port 8000

# 常驻/排障容器（保持运行后 docker exec 进去）
docker run -d --name rvocs-vllm --network=host --ipc=host \
  --device=/dev/kfd --device=/dev/dri \
  --security-opt seccomp=unconfined -v /models:/models:ro \
  rvocs-vllm-rocm10.0.0-r9700-amd64:vllm0.27.0 sleep infinity
```

### 3. 支持范围与已知限制

| 项 | 状态 |
|---|---|
| 宿主架构 | riscv64 / x86_64（aarch64 未纳入支持范围） |
| `tt-host` | x86_64 已发布 `.deb`；riscv64 交付包暂未发布 |
| `tt-stack` | x86_64 已发布镜像；riscv64 镜像暂未发布 |
| `therock` | riscv64 已发布源码构建镜像（v0.2.2）；x86_64 为 AMD 官方镜像改名版（`vllm0.27.0`），只下载不构建 |
| `--deploy` | 暂未开放，按 `docs/DEPLOY.md` 的 `docker run` 示例启动 |
| 多卡 / 大模型 | 测试数据见 `rvocs-v1.0.1.TestReport.xlsx`；更大规模组合仍在推进 |

### 4. 校验方式

```bash
./rvocs.sh --list-releases                              # 确认产物与版本
./rvocs.sh --target tt-host --arch x86 --download       # 宿主机包
./rvocs.sh --target tt-stack --arch x86 --download      # Tenstorrent 镜像
./rvocs.sh --target therock --arch riscv --download     # AMD 镜像（riscv64，源码构建）
./rvocs.sh --target therock --arch x86 --download       # AMD 镜像（x86_64，官方镜像改名）
```

`--download` 拉镜像后只保留本地短名（registry 前缀的 tag 会被删除），`docker images` 中每个镜像只有一条记录。

---

## v1.0.1 · 2026-11-10

编排层 `rvocs-main` v1.0.1：CLI 精简后的首个对外版本。

- 新增 `--list-releases`（按 target + 架构列出已发布产物）与 `--clone`（显式获取厂商仓库）；
- 移除 `--status` / `--verify` / `--bom` / `--sync` / `--dry-run` / `--yes` / `--no-clone`，
  `--deploy` 暂不开放（容器启动见 `docs/DEPLOY.md` 的 `docker run` 示例）；
- 发布产物集中到 `RELEASES.list` 维护，`--download` 与内部部署 helper 共用同一份清单。

### 1. 产物总览

| # | 产物 | target | 平台 | 上游基线 |
|---|---|---|---|---|
| 1 | `rvocs-tt-deps_0.1.0_amd64.deb` | `tt-host` | x86_64 宿主机 | tt-kmd 2.11.0 / tt-umd 0.9.14（见 2.1） |
| 2 | `rvocs-vllm-tt-amd64:v0.1.0` | `tt-stack` | x86_64 + Wormhole / Blackhole | TT-Metal v0.79.0-rc11（见 2.2） |
| 3 | `rvocs-vllm-therock10.0-r9700-riscv64:v0.2.2` | `therock` | riscv64 + R9700（gfx1201） | ROCm 10.0.0（见 2.3） |

- 镜像：`swr.cn-east-3.myhuaweicloud.com/cloud-mdgx/<artifact>`（华为云 SWR 公共命名空间）；
- `.deb`：GitHub Releases，`RVOCs-org/rvocs-hcs-tenstorrent` 的 `v0.1.0` 标签。

### 2. 产物明细

#### 2.1 `rvocs-tt-deps_0.1.0_amd64.deb` — 宿主机依赖

- 内容：tt-kmd 内核驱动（DKMS 或预编译）、tt-smi / tt-flash / tt-topology（系统级安装，不建 venv）、
  持久化 1G hugepages、udev 规则；
- 适用：Debian / Ubuntu x86_64 宿主机；与发行版自带的 `tt-smi` / `tt-flash` / `tt-topology` 冲突（`Conflicts:`）。

```bash
./rvocs.sh --target tt-host --arch x86 --download   # -> work/packages/rvocs-tt-deps_0.1.0_amd64.deb
./rvocs.sh --target tt-host --arch x86 --install
```

内部组件的上游代码版本（`tag/ref @ commit`）：

| 组件 | tag / ref | commit | 作用 |
|---|---|---|---|
| tt-kmd | `ttkmd-2.11.0` | `c05f2246` | 内核驱动（DKMS），提供 `/dev/tenstorrent` |
| tt-umd | `v0.9.14` | `5ad28496` | 用户态驱动与 nanobind 绑定（按工具元数据自动对齐） |
| tt-smi | `v6.8.0` | `e25a4652` | 设备状态与工具链 |
| tt-flash | `v4.1.0` | `8c749673` | 固件烧写 |
| tt-topology | `v1.2.20` | `7bd675f8` | 拓扑配置 |

> 包内 `VERSION` 为 `0.1.0`（bundle.version `v0.1.0`），控制信息 `Version: 0.1.0`；资产名用去掉 `v` 的版本号，release tag 仍是 `v0.1.0`。包体约 179 MB，其中 `wheelhouse/` 占 184 MB（离线重装工具用）。

#### 2.2 `rvocs-vllm-tt-amd64:v0.1.0` — Tenstorrent 推理镜像

- 平台：x86_64 宿主 + Wormhole / Blackhole 系列（n300 等）；
- 基础镜像：`ghcr.io/tenstorrent/tt-inference-server/vllm-tt-metal-src-dev-ubuntu-22.04-amd64:0.22.0-v0.79.0-rc11-d84049e`
  （上游 Dockerfile 路径，`fetch → image → verify`）。

```bash
./rvocs.sh --target tt-stack --arch x86 --download   # -> rvocs-vllm-tt-amd64:v0.1.0
```

上游组件：

| 组件 | tag / ref | commit | 说明 |
|---|---|---|---|
| tt-metal | `v0.79.0-rc11` | `29f93c91` | TT-Metalium / TT-NN 核心 |
| tt-inference-server | commit（原 `v0.22.0` 标签已指向别处） | `0da24a9d` | 官方 Dockerfile、入口与 model_spec |
| vllm-tt-plugin | `d84049e`（main） | `d84049ed` | vLLM 平台插件（内部 pin `vllm==0.30.0`） |
| sfpi | commit（`7.78.0` 标签已指向别处） | `fe971db5` | riscv-tt-elf 交叉工具链源码 |
| tt-smi（镜像内） | `v3.1.1` | `a2791bfe` | 独立 venv 中的设备工具 |

测试数据：

![Qwen3-8B / n300 单请求 decode rate（ISL≈1024，OSL=128）](docs/assets/v1.0.1/Qwen3-8B_n300_decode_rate.png)

#### 2.3 `rvocs-vllm-therock10.0-r9700-riscv64:v0.2.2` — AMD 推理镜像

- 平台：riscv64 宿主（内核 ≥ `7.0.0-31-generic`）+ Radeon AI PRO R9700（gfx1201 / gfx120X-all）；
- 镜像内提供 ROCm 用户态、torch / torchvision / triton / vLLM 与 `vllm serve` 入口；
- 宿主侧只需 amdgpu 驱动与 `/dev/kfd`、`/dev/dri`。

```bash
./rvocs.sh --target therock --arch riscv --download   # -> rvocs-vllm-therock10.0-r9700-riscv64:v0.2.2
```

上游组件：

| 组件 | tag / ref | commit | 说明 |
|---|---|---|---|
| TheRock | `therock-10.0` | `16adc4d8` | ROCm 超级工程（组件由上游统一 pin） |
| ROCm | `10.0.0`（stable） | — | 由 TheRock 构建，含 RCCL / NCCL |
| PyTorch | `release/2.13`（`2.13.0a0`） | `cf30153c` | ROCm/HIP 后端 |
| torchvision | `v0.28.0` | — | 与 PyTorch 2.13 配套 |
| Triton | `v3.7.0` | `5f3f125e` | |
| vLLM | `v0.29.0` | `98dff2a8` | 镜像内 wheel 自报 `0.29.1.dev0+g98dff2a81` |
| RCCL / NCCL | ROCm 10.0.0 内置 | — | 未单独 pin |

测试数据：

![vLLM Bench 单请求 decode rate（镜像 v0.2.2，vLLM 0.29.1）](docs/assets/v1.0.1/vllm-bench-decode-v0.2.2.png)

测试环境：Radeon AI PRO R9700（按 tp / ep 配置）、ROCm 10.0.0、镜像内 vLLM 0.29.1（wheel 版本）。

#### 2.4 测试报告

测试结果不在本文件中展开；请到 [Releases v1.0.1](https://github.com/RVOCs-org/rvocs-main/releases/tag/v1.0.1)
下载 `rvocs-v1.0.1.TestReport.xlsx`。

### 3. 支持范围与已知限制

| 项 | 状态 |
|---|---|
| 宿主架构 | riscv64 / x86_64（aarch64 未纳入支持范围） |
| `tt-host` | x86_64 已发布 `.deb`；riscv64 交付包暂未发布 |
| `tt-stack` | x86_64 已发布镜像；riscv64 镜像暂未发布 |
| `therock` | riscv64 已发布镜像；x86_64 待支持 |
| `--deploy` | 暂未开放，按 `docs/DEPLOY.md` 的 `docker run` 示例启动 |
| 多卡 / 大模型 | tp=2 / tp=4 数据见上；更大规模组合仍在推进 |

### 4. 校验方式

```bash
./rvocs.sh --list-releases                              # 确认产物与版本
./rvocs.sh --target tt-host --arch x86 --download       # 宿主机包
./rvocs.sh --target tt-stack --arch x86 --download      # Tenstorrent 镜像
./rvocs.sh --target therock --arch riscv --download     # AMD 镜像
```

`--download` 拉镜像后只保留本地短名（registry 前缀的 tag 会被删除），`docker images` 中每个镜像只有一条记录。
