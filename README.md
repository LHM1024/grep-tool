# grep-tool

用 C++17 编写的命令行文本查找工具：逐行读取文件，输出包含指定字面子串的行。

## 用法

```powershell
./grep.exe file.txt string
```

- `file.txt`：待搜索的文件路径。
- `string`：要查找的字符串，区分大小写，按字面子串匹配（不支持正则表达式，也不解析 `-x` 等选项）。

假设 `file.txt` 的内容为：

```text
apple pie
banana
pineapple
```

执行 `./grep.exe file.txt apple` 会输出：

```text
apple pie
pineapple
```

## 行为说明

- 按原始字节比较，适合 UTF-8 文本；Windows 下文件路径和参数以 Unicode 接收，模式转换成 UTF-8 后匹配。
- 命中行原样输出，保留每行原有的 LF/CRLF 行尾；文件最后一行若没有换行，输出时会补一个 `\n`。
- 空字符串模式匹配所有行；空文件不算命中。
- 逐行流式处理，没有固定的行长上限（受可用内存限制）；模式不能跨行。

| 返回码 | 含义 |
| --- | --- |
| `0` | 至少有一行命中 |
| `1` | 没有任何行命中 |
| `2` | 参数错误、文件无法打开或读写失败 |

## 构建

需要 CMake 3.16+ 和 MinGW-w64 g++（已使用 g++ 16.2 验证）。

```powershell
cmake -S . -B build -G "MinGW Makefiles" -DCMAKE_BUILD_TYPE=Release
cmake --build build
```

构建后会在项目根目录生成 `grep.exe`。MinGW 构建会静态链接运行时库，生成的程序不依赖 MinGW 的 DLL。

## 测试

```powershell
python tests/test_grep.py ./grep.exe
```

## 样例文件

- [samples/sample.txt](samples/sample.txt)：5 行小样例，用于快速试用：`./grep.exe samples/sample.txt needle` 会输出 2 行。
- [samples/benchmark.txt](samples/benchmark.txt)：并行基准使用的样例，ASCII + LF，33,554,488 字节、384,072 行，其中 385 行命中 `BENCHMARK_NEEDLE_7F3A9C`（每 997 行出现一次），SHA-256 为 `3ee0c49b868c4ce27e0efef81f52416eb62ee21732e4e9e718ad415de1b404d5`。
- 样例可复现生成：`python tools/generate_sample.py`。可附加 `--size-mib 64` 或 `--output path` 调整大小和位置。

## 并行基准测试

每个平台都提供一套可直接运行的脚本，让 **OS 原生搜索** 与 **本程序** 同时开始、并发执行，并分别报告两者耗时和并行总墙钟时间。每轮还会逐字节校验两个搜索的输出，不一致或异常退出会让脚本以非零状态结束。

| 平台 | 入口 | OS 原生搜索 | 本程序 |
| --- | --- | --- | --- |
| Windows | [bench/bench.bat](bench/bench.bat) 或 [bench/bench.ps1](bench/bench.ps1) | `findstr.exe /L /C:<string>` | `./grep.exe file string` |
| Linux | [bench/bench.sh](bench/bench.sh) | `grep -F -- <string> file` | `./grep file string`（缺失或过期时由脚本用 `g++` 自动编译） |

并发口径：

- Windows 版通过 `Add-Type` 内嵌一段 C# 辅助类，创建两个独立的 .NET 线程；两个线程用 `Barrier` 同步，放行后各自立即启动 `findstr.exe` 和 `grep.exe` 进程。每个线程用 `Stopwatch` 记录自己的墙钟耗时，`parallel` 记录从放行前到两个线程都结束的时间。
- Linux 的 POSIX sh 没有线程 API，因此用两个并发后台 worker（独立进程）实现双路并行：两个 worker 先创建 ready 文件并在命名管道上阻塞，主进程确认就绪后写管道同时放行。每个 worker 以同一个 `start_ns` 为起点，`parallel` 取两个结束时间的较大值减去起点。
- 每一轮都真正同时运行两个搜索进程，不是先跑一个再跑另一个。默认先做 2 轮 warmup（不计入统计），再做 7 轮测量，报告中位数、均值和最小值。并发搜索会争用 CPU 和内存带宽，Windows 上还可能遇到偶发的系统调度尖峰，因此建议以中位数为主要参考。
- 默认模式为 `BENCHMARK_NEEDLE_7F3A9C`，默认样例为 `samples/benchmark.txt`。搜索均按字面量处理，不带正则语义。

Windows 用法：

```powershell
.\bench\bench.bat
powershell -NoProfile -ExecutionPolicy Bypass -File .\bench\bench.ps1 -Rounds 7 -Warmup 2
powershell -NoProfile -ExecutionPolicy Bypass -File .\bench\bench.ps1 -Sample .\samples\sample.txt -Pattern needle -Rounds 3 -Warmup 1
```

`bench.ps1` 参数：`-Sample`（文件路径）、`-Pattern`（字面量）、`-Rounds`（默认 7）、`-Warmup`（默认 2）。`bench.bat` 只是把全部参数原样转发给 `bench.ps1`。

Linux 用法：

```sh
sh bench/bench.sh
sh bench/bench.sh -r 7 -w 2
sh bench/bench.sh -f /path/to/file.txt -p 'literal string'
```

`bench.sh` 参数：`-f/--file`、`-p/--pattern`、`-r/--rounds`（默认 7）、`-w/--warmup`（默认 2）、`-h/--help`。可选环境变量：`NATIVE_GREP`（覆盖原生 `grep` 命令）、`GREP_TOOL`（指定已编译的本程序）、`CXX`（默认 `g++`）。

### 本机实测参考

以下为 2026-12-19 在开发机上的 7 轮中位数快照。Windows 环境为 Windows 10 22H2（19045）、Intel i5-13600KF（20 逻辑核）、31.8 GiB RAM；Linux 环境为 WSL2 Ubuntu 26.04.1 LTS（内核 6.18.58.1-microsoft-standard-WSL2，GNU grep 3.12，g++ 15.2）。Linux 测量时把样例复制到了 Linux 原生 `/tmp` 文件系统，避免 `/mnt/f` 的 9p I/O 干扰。

| 平台与对比 | 原生搜索中位数 | 本程序中位数 | 两者并行时总耗时中位数 |
| --- | ---: | ---: | ---: |
| Windows：`findstr.exe` 对 `grep.exe` | 59.39 ms | 87.58 ms | 87.72 ms |
| Linux：`grep -F` 对 `grep-tool` | 9.98 ms | 16.64 ms | 16.64 ms |

`parallel` 是从两个搜索同时开始到较慢者完成的总墙钟时间，所以接近两者耗时的较大值。上表只是当前机器、当前缓存与负载下的一次运行快照，数值会随环境变化，Windows 与 Linux 的绝对值也不宜直接跨平台比较。完整原始输出见 [bench/results-windows.txt](bench/results-windows.txt) 和 [bench/results-linux.txt](bench/results-linux.txt)。
