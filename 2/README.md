# Solana 核心源码选编 · 第二辑

本辑收录 1,000 份源码，按项目保留上游文件名、目录结构和原文。下方的项目链接用于浏览本辑，提交号指向上游完整工程。

| 项目 | 文件数 | 版本 | 上游提交 |
| --- | ---: | --- | --- |
| [Agave](01-Agave/) | 450 | master | [3e2d2a39](https://github.com/anza-xyz/agave/tree/3e2d2a39374b71f33cffdc3f4217edda50b5e43a) |
| [Firedancer](02-Firedancer/) | 430 | v26.12.2 | [afdbf90c](https://github.com/firedancer-io/firedancer/tree/afdbf90cb074df301550fed6f7a5c9d543d8d76c) |
| [Anchor](04-Anchor/) | 120 | 1.0.2 · origin/master | [94df365f](https://github.com/otter-sec/anchor/tree/94df365f8442a3acb6403ba4348d1b5b0a90f3ed) |

## 阅读入口

- **Agave**　[交易调度](01-Agave/core/src/banking_stage/transaction_scheduler/scheduler.rs) · [账户存储](01-Agave/accounts-db/src/account_storage.rs) · [程序缓存](01-Agave/program-runtime/src/program_cache/entry.rs) · [账本修复](01-Agave/core/src/repair/serve_repair.rs) · [快照恢复](01-Agave/runtime/src/serde_snapshot.rs)
- **Firedancer**　[交易构造](02-Firedancer/src/ballet/txn/fd_txn_build.c) · [拓扑管理](02-Firedancer/src/disco/topo/fd_topo.c) · [投票循环](02-Firedancer/src/choreo/votor/fd_votor_loop.h) · [分片修复](02-Firedancer/src/disco/repair/fd_repair_strat.c) · [快照加载](02-Firedancer/src/discof/restore/fd_snapld_tile.c)
- **Anchor**　[宏与序列化](04-Anchor/lang/derive/serde/src/lib.rs) · [IDL 转换](04-Anchor/idl/src/convert.rs) · [代币程序接口](04-Anchor/spl/src/token_interface.rs) · [Rust 客户端](04-Anchor/client/src/nonblocking.rs) · [TypeScript 账户编码](04-Anchor/ts/packages/anchor/src/coder/borsh/accounts.ts)

## 选取与核对

优先收录验证节点运行、交易处理和框架调用所依赖的实现、接口及关键数据结构。排除了第一辑的 200 份源码、重复内容、独立测试、基准、示例和第三方目录。SPL Stake Pool 的 8 份程序实现均已在第一辑收录，本辑没有重复纳入。

本辑包含 547 份 Rust 源码、211 份 C 源码、219 份 C 头文件和 23 份 TypeScript 源码。可在本目录运行 `sha256sum -c SHA256SUMS` 逐项核对 [校验清单](SHA256SUMS)。构建和测试请使用上游完整工程。

## 许可与声明

保留各项目原有的许可和署名。参见 [Agave 许可](01-Agave/LICENSE)、[Firedancer 许可](02-Firedancer/LICENSE)、[Firedancer 声明](02-Firedancer/NOTICE) 和 [Anchor 许可](04-Anchor/LICENSE)。
