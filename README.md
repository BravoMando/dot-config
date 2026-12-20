# Neovim C/C++ 配置

用于 C/C++（CMake / Makefile）开发的个人 Neovim 配置。要求 **Neovim 0.12+**，全部使用 Neovim 原生机制：插件用 `vim.pack`，语言服务用 `vim.lsp.config` / `vim.lsp.enable`，补全用 `vim.lsp.completion`，调试用 nvim-dap + CodeLLDB。没有插件管理器，也没有设置脚本。

## 安装

把仓库的 `nvim` 目录放到 Neovim 配置目录（Linux/macOS 为 `~/.config/nvim`，Windows 为 `%LOCALAPPDATA%\nvim`）：

```sh
git clone https://github.com/BravoMando/dot-config ~/.local/share/dot-config
ln -s ~/.local/share/dot-config/nvim ~/.config/nvim
```

首次启动需要联网：`vim.pack` 会提示确认安装插件，随后 Mason 在后台下载开发工具，装完自动启用，不必重启。

| 自动安装（Mason） | 用途 |
| --- | --- |
| clangd | C/C++ 补全、跳转、诊断、clang-tidy、格式化 |
| clang-format | clangd 未就绪时的格式化兜底 |
| neocmakelsp | CMake 补全与诊断 |
| CodeLLDB | 断点、单步、变量、调用栈 |
| tree-sitter-cli | 编译语法解析器 |

`:Mason` 查看进度，`:MasonLog` 看失败原因，`:DevToolsInstall` 重试。

### 需要自己准备

这些是外部工具，Mason 不管：

- **CMake**（建议再加 **Ninja**）、Git、C/C++ 编译器（推荐 LLVM 的 `clang` / `clang++`，也可用 GCC / MSVC）
- **fzf**：搜索界面；**fd**（或 `rg`）列文件、**ripgrep** 搜内容
- **tree-sitter 解析器**需要 C 编译器；Linux 上还需要 curl/wget、tar、gzip、unzip 供 Mason 下载

Arch 示例：`sudo pacman -S fzf fd ripgrep cmake ninja clang`

## 使用

`<Space>` 是 leader。按下 `<Space>` 后会有 mini.clue 提示后续键位，快捷键可用 `<Space>fk` 查询。

### 构建与运行

在项目根目录打开 Neovim（根目录由 `.git` 或 `.clangd` 判定），构建输出进入 quickfix，`[q` / `]q` 跳转错误，失败时不会继续运行或调试。

| 键 | 命令 | 说明 |
| --- | --- | --- |
| `<F7> / <Space>pb` | `:DevBuild` | 构建（无缓存时先配置） |
| `<F6> / <Space>pr` | `:DevRun` | 构建并运行选中目标 |
| `<Space>pc` | `:DevConfigure` | 配置 CMake，可带参数：`:DevConfigure -DCMAKE_CXX_STANDARD=23` |
| `<Space>pp` | `:DevPreset` | 选择 `CMakePresets.json` 中的 configure preset |
| `<Space>pt` | `:DevTarget` | 重新选择可执行目标 |
| `<Space>ps` | `:DevStop` | 停止正在进行的构建任务 |
| `<Space>pT` | `:DevTest` | 运行 ctest |
| `<Space>pf` | `:DevFile` | 单独编译并运行当前文件（临时脚本很有用） |

`:DevFile!` 只编译不运行；默认带 ASan + UBSan，`:DevSanitize` 切换。程序参数在弹出的输入框里以 JSON 数组给出，例如 `["--file", "a b.txt"]`；`:DevFile` 则直接在命令行传参。

默认构建目录 `build/`、构建类型 `Debug`；有 `CMakePresets.json` 时使用其中的 `binaryDir`。这几个值在运行时读取，随时可以用 `:lua` 改，或写进自己的配置：

```lua
vim.g.cxx_build_type = "RelWithDebInfo"   -- Debug / Release / ...
vim.g.cxx_build_dir = "build-dev"          -- 相对项目根或绝对路径
vim.g.cxx_file_args = { "-std=c++23", "-g" } -- :DevFile 的编译参数
```

### 调试

| 键 | 说明 |
| --- | --- |
| `<F5>` | 直接调试已有可执行文件（不重新构建）/ 会话中继续 |
| `<Space>dd` / `:DevDebug` | 构建后调试 |
| `<Space>b / <Space>B / <Space>dp` | 断点 / 条件断点 / logpoint |
| `<F10> / <F11> / <F12>` | 步过 / 步入 / 步出 |
| `<S-F5>` / `<Space>dq` | 终止会话（`<Space>dQ` 为断开） |
| `<Space>dw / <Space>de` | 监视选中表达式 / 悬浮求值 |
| `<Space>dv` | 开关 dap-view 面板（`<Space>dc` 关闭） |
| `<Space>d` + `W/S/E/B/T/R/C` | 跳到 watches / scopes / exceptions / breakpoints / threads / REPL / console |
| `<Space>da` | 附加到进程 |

会话开始后调试面板自动打开（`auto_toggle`），`<Space>dq` 结束后收起。项目可以有 `.nvim/debug.lua` 返回一个 DAP 配置表（用于固定的启动参数、`initCommands` 等），存在时优先于自动检测的目标。数据断点、`gdb` 命令等直接通过 `<Space>dR` 的 REPL 使用。

### 编辑与导航

| 键 | 说明 |
| --- | --- |
| `<Space>ff / <Space>fg` | 项目文件 / 全文搜索 |
| `<Space>fb / <Space>fh / <Space>fk` | 缓冲区 / 帮助 / 快捷键 |
| `<Space>fs / <Space>fS / <Space>fd` | 文档符号 / 工程符号 / 诊断 |
| `<Space>e / <Space>E` | 当前文件目录 / 工作目录的文件浏览器 |
| `gd / gD / K` | 定义 / 声明 / 悬浮文档（原生 `gr` 看引用） |
| `<Space>ca / <Space>cr` | 代码操作 / 重命名 |
| `<Space>cf / <Space>cF` | 格式化当前文件 / 切换保存时自动格式化 |
| `<Space>ch` | 切换 inlay hints |
| `<Space>cs / <Space>ct / <Space>cT` | 头文件↔源文件 / 子类型 / 父类型（clangd） |
| `<Space>ce / <Space>cl` | 当前行诊断 / 诊断写入 quickfix |
| `<Space>w` | 保存文件 |
| `<Space>q`、`[q` / `]q` | 打开 quickfix、上一条 / 下一条错误 |
| `<Space>mp` | 切换 Markdown 渲染 |
| `Tab / S-Tab / <C-Space>` | 补全菜单与 snippet 跳转 / 手动触发补全 |

文件浏览器内：`h`/`l` 进出，`q` 关闭，`gs` 保存变更，`g.` 显示隐藏文件。mini.nvim 另外提供 `sa`/`sd`/`sr`（包围字符）、增强的文本对象 `ic`/`ac`、以及 `mini.diff` 的缓冲区改动标记。

常用选项：行号 + 相对行号、两空格缩进（Makefile / TSV 用真实 Tab）、持久撤销、系统剪贴板（有 provider 时）、81 列参考线、Treesitter 折叠（c / cpp / lua / cmake / markdown）。

### 维护

```lua
:lua vim.pack.update()      -- 更新插件（重启后生效）
:Mason                      -- 更新 Mason 工具
:DevLspRestart              -- 重启 clangd（改了 .clangd / compile_commands.json 后）
:DevParsersInstall          -- 补装缺失的 tree-sitter 解析器
```

建议把 Neovim 生成的 `nvim-pack-lock.json` 纳入版本控制以固定插件版本；`plugins.lua` 里对 `mini.nvim` 用 `stable`、`nvim-treesitter` 用 `main`、`nvim-dap-view` 固定 `v1.3.0`。

## 文件结构

| 文件 | 职责 |
| --- | --- |
| `init.lua` | 版本检查、按顺序加载模块（单模块失败只提示不中断） |
| `plugins.lua` | `vim.pack.add` 插件清单 |
| `basic.lua` | 选项、基础键位、`gf` 的头文件搜索路径 |
| `editing.lua` | mini.statusline / pairs / surround / ai / diff / notify / clue |
| `colorscheme.lua` / `devicons.lua` | Catppuccin Mocha / 图标 |
| `mason-tools.lua` | 工具自动安装与 `DevToolReady` 事件 |
| `lsp.lua` / `completion.lua` | clangd、neocmakelsp、诊断、格式化 / 原生补全与 snippet |
| `treesitter.lua` | 解析器安装、原生高亮与折叠 |
| `project.lua` | 根目录、CMake Presets / File API、构建、运行、CTest |
| `dap-config.lua` | CodeLLDB、dap-view、调试键位 |
| `fuzzy.lua` / `mini-files.lua` / `markdown.lua` | 搜索 / 文件浏览 / Markdown 渲染 |

仓库内的 `.tmux.conf` 独立于 Neovim：前缀改为 `C-a`，开启鼠标，`h`/`j`/`k`/`l` 移动窗格，`|` / `-` 左右 / 上下切分，`C-a z` 全屏当前窗格、`C-a Z` 连状态栏一起隐藏（再按一次恢复）。
