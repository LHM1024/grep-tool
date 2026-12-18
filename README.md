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
