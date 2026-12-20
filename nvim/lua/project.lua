-- nvim/lua/project.lua
local M = { jobs = {}, selections = {} }
local startup_dir = vim.fn.getcwd()
local function notify(message, level) vim.notify(message, level or vim.log.levels.INFO) end
function M.root(buf)
  buf = buf or 0
  local name = vim.bo[buf].buftype == "" and vim.api.nvim_buf_get_name(buf) or ""
  local start = name ~= "" and vim.fs.dirname(name) or vim.fn.getcwd()
  return vim.fs.root(start, { { ".git", ".clangd" } }) or startup_dir
end
local function is_absolute(path)
  return path:sub(1, 1) == "/" or path:match("^%a:[/\\]") ~= nil or path:sub(1, 2) == "\\\\"
end
local function split_args(text)
  local args, current, quote = {}, {}, nil
  for char in text:gmatch(".") do
    if quote then
      if char == quote then quote = nil else current[#current + 1] = char end
    elseif char == '"' or char == "'" then
      quote = char
    elseif char:match("%s") then
      if #current > 0 then args[#args + 1] = table.concat(current); current = {} end
    else
      current[#current + 1] = char
    end
  end
  if #current > 0 then args[#args + 1] = table.concat(current) end
  return args
end
function M.build_type()
  return vim.g.cxx_build_type or "Debug"
end
local function read_json(path)
  local ok, data = pcall(function() return vim.json.decode(table.concat(vim.fn.readfile(path), "\n")) end)
  return ok and data or nil
end
-- ===== CMakePresets.json =====
-- configurePresets drive both the build directory and the configure command.
-- CMakeUserPresets.json is deliberately not merged.
local function expand_macros(text, root, name)
  if type(text) ~= "string" then return text end
  text = text:gsub("%${sourceDirName}", vim.fs.basename(root))
  text = text:gsub("%${sourceDir}", root)
  text = text:gsub("%${presetName}", name)
  text = text:gsub("%${userDir}", vim.fn.stdpath("config"))
  return (text:gsub("%$env{(.-)}", function(v) return vim.env[v] or "" end))
end
local function resolve_preset(all, name, depth)
  depth = depth or 0
  if depth > 8 then return nil end
  for _, p in ipairs(all or {}) do
    if p.name == name then
      local merged = {}
      for _, parent in ipairs(p.inherits or {}) do
        local base = resolve_preset(all, parent, depth + 1)
        if base then for k, v in pairs(base) do merged[k] = v end end
      end
      for k, v in pairs(p) do if k ~= "inherits" then merged[k] = v end end
      merged.name = name
      return merged
    end
  end
  return nil
end
function M.presets(root)
  root = root or M.root()
  local path = root .. "/CMakePresets.json"
  if vim.fn.filereadable(path) == 0 then return {} end
  local stat = vim.uv.fs_stat(path)
  local cached = M._presets and M._presets[root]
  if cached and stat and cached.mtime == stat.mtime then return cached.list end
  local data = read_json(path)
  local list = {}
  if type(data) == "table" then
    for _, raw in ipairs(data.configurePresets or {}) do
      local p = resolve_preset(data.configurePresets, raw.name) or raw
      -- hidden presets only exist to be inherited from; offering them in
      -- :DevPreset would configure a build directory nobody asked for
      if not p.hidden then
        list[#list + 1] = {
          name = raw.name,
          displayName = p.displayName or raw.name,
          binaryDir = expand_macros(p.binaryDir or "${sourceDir}/build", root, raw.name),
          generator = p.generator,
        }
      end
    end
  end
  M._presets = M._presets or {}
  M._presets[root] = { mtime = stat and stat.mtime, list = list }
  return list
end
function M.build_presets(root)
  root = root or M.root()
  local data = read_json((root or "") .. "/CMakePresets.json")
  local out = {}
  if type(data) == "table" then
    for _, b in ipairs(data.buildPresets or {}) do
      out[#out + 1] = { name = b.name, configure = b.configurePreset }
    end
  end
  return out
end
-- Remembered per root; defaults to the preset whose name mentions the active
-- build type so a Debug request does not silently pick a Release preset.
function M.preset(root)
  root = root or M.root()
  local list = M.presets(root)
  if #list == 0 then return nil end
  M.preset_selection = M.preset_selection or {}
  local chosen = M.preset_selection[root]
  if not chosen then
    local want = M.build_type():lower()
    for _, p in ipairs(list) do
      if p.name:lower():find(want, 1, true) then chosen = p.name; break end
    end
    chosen = chosen or list[1].name
    M.preset_selection[root] = chosen
  end
  for _, p in ipairs(list) do if p.name == chosen then return p end end
  return list[1]
end
function M.build_preset(root)
  local cfg = M.preset(root)
  if not cfg then return nil end
  for _, b in ipairs(M.build_presets(root)) do
    if b.configure == cfg.name then return b.name end
  end
  return nil
end
function M.build_dir(root)
  root = root or M.root()
  -- an explicit g:cxx_build_dir always overrides the preset's binaryDir
  if vim.g.cxx_build_dir then
    if is_absolute(vim.g.cxx_build_dir) then return vim.g.cxx_build_dir end
    return vim.fs.joinpath(root, vim.g.cxx_build_dir)
  end
  local cfg = M.preset(root)
  if cfg then return cfg.binaryDir end
  return vim.fs.joinpath(root, "build")
end
local function configured_build_type(dir)
  local path = dir .. "/CMakeCache.txt"
  if vim.fn.filereadable(path) == 0 then return nil end
  for _, line in ipairs(vim.fn.readfile(path)) do
    local value = line:match("^CMAKE_BUILD_TYPE:STRING=(.*)$")
    if value then return value ~= "" and value or nil end
  end
  return nil
end
function M.targets(root)
  local dir = M.build_dir(root)
  local replies = vim.fn.glob(dir .. "/.cmake/api/v1/reply/index-*.json", false, true)
  table.sort(replies)
  local index = replies[#replies] and read_json(replies[#replies])
  local ref = index and index.reply and index.reply["codemodel-v2"]
  local model = ref and ref.jsonFile and read_json(dir .. "/.cmake/api/v1/reply/" .. ref.jsonFile)
  if not model then return {} end
  local config
  for _, item in ipairs(model.configurations or {}) do
    if item.name == M.build_type() then config = item; break end
  end
  if not config then
    for _, item in ipairs(model.configurations or {}) do
      if item.name == "Debug" or item.name == "" then config = item; break end
    end
  end
  config = config or (model.configurations or {})[1]
  local result = {}
  for _, ref in ipairs(config and config.targets or {}) do
    local target = read_json(dir .. "/.cmake/api/v1/reply/" .. ref.jsonFile)
    if target and target.type == "EXECUTABLE" and target.artifacts and target.artifacts[1] then
      local path = target.artifacts[1].path
      if not vim.startswith(path, "/") and not path:match("^%a:[/\\]") then path = vim.fs.joinpath(dir, path) end
      result[#result + 1] = { name = target.name, path = path }
    end
  end
  table.sort(result, function(a, b) return a.name < b.name end)
  return result
end
local function strip_ansi(text)
  return text:gsub("\27%[[%d;?]*%a", "")
end
local function normalize_cmake(lines)
  local result = {}
  for _, line in ipairs(lines) do
    local file, lnum, func = line:match("^CMake Error at (.-):(%d+) %((.-)%)%s*:?%s*$")
    if file then
      result[#result + 1] = ("%s:%s: error: CMake error in %s"):format(file, lnum, func)
    else
      file, lnum, func = line:match("^CMake Warning at (.-):(%d+) %((.-)%)%s*:?%s*$")
      if not file then
        file, lnum, func = line:match("^CMake Warning %(.-%) at (.-):(%d+) %((.-)%)%s*:?%s*$")
      end
      if file then
        result[#result + 1] = ("%s:%s: warning: CMake warning in %s"):format(file, lnum, func)
      else
        result[#result + 1] = line
      end
    end
  end
  return result
end
local function errorformat()
  local extra = {
    -- blank lines between diagnostics
    "%-G",
    -- cmake progress chatter: "[ 50%] Building CXX object ...", "[100%] Linking"
    "%-G[%\\s%#%\\d%\\+%%] %m",
    -- gcc/clang wrap each diagnostic in context and source-echo lines. Without
    -- these ignores one warning produced four quickfix entries.
    "%-G%f: In function %m",
    "%-G%f: In member function %m",
    "%-G%f: In lambda function:",
    "%-G%f: At global scope:",
    "%-GIn file included from %f:%l:%c,",
    "%-G%\\s%#from %f:%l:%c,",
    "%-G%\\s%#%\\d%\\+ | %m", -- "    4 | int main(int argc, ...) {"
    "%-G%\\s%#|%\\s%#%m",      -- "      |                    ~~~~^~~~"
    -- the diagnostics themselves
    "%f:%l:%c: %trror: %m",
    "%f:%l:%c: %tarning: %m",
    "%f:%l:%c: %tote: %m",
    "%f:%l: %trror: %m",
    "%f:%l: %tarning: %m",
    "%f:%l: %tote: %m",
  }
  return table.concat(extra, ",") .. "," .. vim.o.errorformat
end
local function save_files()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified and vim.bo[buf].buftype == "" and vim.api.nvim_buf_get_name(buf) ~= "" then
      local ok, err = pcall(vim.api.nvim_buf_call, buf, function() vim.cmd("silent write") end)
      if not ok then return nil, err end
    end
  end
  return true
end
-- -I / -isystem directories pulled out of the compilation database, so 'path'
-- matches what the real build sees (vendored deps included) instead of a slow
-- recursive '**' scan of the whole tree.
function M.include_dirs(root)
  root = root or M.root()
  local source
  for _, path in ipairs({ root .. "/compile_commands.json", M.build_dir(root) .. "/compile_commands.json" }) do
    if vim.fn.filereadable(path) == 1 then source = read_json(path); break end
  end
  if type(source) ~= "table" then return {} end
  local seen, out = {}, {}
  for _, entry in ipairs(source) do
    local args = entry.arguments
    if not args and entry.command then args = split_args(entry.command) end
    for i, arg in ipairs(args or {}) do
      local dir
      if arg == "-I" or arg == "-isystem" or arg == "/I" then dir = args[i + 1]
      elseif arg:sub(1, 2) == "-I" then dir = arg:sub(3)
      elseif arg:sub(1, 9) == "-isystem=" then dir = arg:sub(10) end
      -- clangd also emits -internal-isystem/-resource-dir; those point at
      -- toolchain headers and make gf jump into libstdc++ internals
      if dir and dir ~= "" and not dir:find("resource-dir") and not seen[dir] then
        seen[dir] = true
        out[#out + 1] = dir
      end
    end
  end
  return out
end

function M.is_executable(path)
  return vim.fn.filereadable(path) == 1 or vim.fn.executable(path) == 1
end
function M.refresh(root, target)
  if M.is_executable(target.path) then return target end
  for _, item in ipairs(M.targets(root)) do
    if item.name == target.name then return item end
  end
  return nil
end
function M.execute(root, argv, callback)
  if M.jobs[root] then notify("A project task is already running", vim.log.levels.WARN); return end
  if vim.fn.executable(argv[1]) ~= 1 then notify("Missing build tool: " .. argv[1], vim.log.levels.ERROR); return end
  local saved, err = save_files()
  if not saved then notify(tostring(err), vim.log.levels.ERROR); return end
  local title = table.concat(argv, " ")
  notify("Running: " .. title)
  local ok, process = pcall(vim.system, argv, { cwd = root, text = true }, function(result)
    vim.schedule(function()
      M.jobs[root] = nil
      if M.last_root == root then M.last_root = nil end
      local output = strip_ansi((result.stdout or "") .. "\n" .. (result.stderr or ""))
      local lines = normalize_cmake(vim.split(output, "\n"))
      table.insert(lines, 1, "Entering directory '" .. root .. "'")
      -- %D tracks the build directory so relative gcc paths resolve; it shows
      -- up as one informational entry, which is normal for make-style output.
      local parsed = vim.fn.getqflist({ lines = lines, efm = "%DEntering directory '%f'," .. errorformat() }).items
      vim.fn.setqflist({}, " ", { title = title, items = parsed })
      if result.code ~= 0 then
        vim.cmd.copen()
        notify("Task failed (" .. result.code .. "); see quickfix", vim.log.levels.ERROR)
      else
        notify("Task finished")
        if callback then callback() end
      end
    end)
  end)
  if ok then
    M.jobs[root] = process
    M.last_root = root
  else
    notify(tostring(process), vim.log.levels.ERROR)
  end
end
function M.stop()
  local job = M.last_root and M.jobs[M.last_root]
  if job then
    job:kill(15)
    notify("Stopping project task in " .. M.last_root)
  else
    notify("No running build task", vim.log.levels.WARN)
  end
end
function M.configure(root, callback, extra)
  root = root or M.root()
  if vim.fn.filereadable(root .. "/CMakeLists.txt") == 0 then
    notify("No CMakeLists.txt in " .. root, vim.log.levels.WARN); return
  end
  local dir = M.build_dir(root)
  vim.fn.mkdir(dir .. "/.cmake/api/v1/query", "p")
  vim.fn.writefile({}, dir .. "/.cmake/api/v1/query/codemodel-v2")
  local cfg = M.preset(root)
  local argv
  if cfg then
    -- -D on the command line overrides the preset's cacheVariables, so the
    -- compilation database clangd needs is guaranteed even if the preset omits it
    argv = { "cmake", "--preset", cfg.name, "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON" }
  else
    argv = { "cmake", "-S", root, "-B", dir, "-DCMAKE_BUILD_TYPE=" .. M.build_type(), "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON" }
    if vim.fn.filereadable(dir .. "/CMakeCache.txt") == 0 and vim.fn.executable("ninja") == 1 then
      vim.list_extend(argv, { "-G", "Ninja" })
    end
  end
  vim.list_extend(argv, extra or {})
  M.execute(root, argv, function()
    M.selections[root] = nil
    require("lsp").restart_clangd()
    if callback then callback() end
  end)
end
function M.build(callback, root, all)
  root = root or M.root()
  if vim.fn.filereadable(root .. "/CMakeLists.txt") == 1 then
    local dir = M.build_dir(root)
    local function build()
      -- a build preset already knows its configure preset's binaryDir
      local bp = M.build_preset(root)
      local argv
      if bp then
        argv = { "cmake", "--build", "--preset", bp, "--parallel" }
      else
        argv = { "cmake", "--build", dir, "--config", M.build_type(), "--parallel" }
      end
      if not all and M.selections[root] then vim.list_extend(argv, { "--target", M.selections[root].name }) end
      M.execute(root, argv, callback)
    end
    local cached_type = configured_build_type(dir)
    if vim.fn.filereadable(dir .. "/CMakeCache.txt") == 0 or (cached_type and cached_type ~= M.build_type()) then
      local selection = M.selections[root]
      M.configure(root, function()
        if selection then
          for _, item in ipairs(M.targets(root)) do
            if item.name == selection.name then M.selections[root] = item; break end
          end
        end
        build()
      end)
    else
      build()
    end
  elseif vim.fn.filereadable(root .. "/Makefile") == 1 then
    M.execute(root, { "make", "-j2" }, callback)
  else
    notify("No CMakeLists.txt or Makefile. Use :DevDebug for an existing executable", vim.log.levels.WARN)
  end
end
function M.input_executable(root, callback)
  vim.ui.input({ prompt = "Path to executable: ", default = M.build_dir(root) .. "/", completion = "file" }, function(path)
    if not path or path == "" then return end
    path = vim.fn.fnamemodify(vim.fn.expand(path), ":p")
    if vim.fn.filereadable(path) ~= 1 then
      notify("Executable not found: " .. path, vim.log.levels.ERROR)
      return
    end
    callback({ name = vim.fs.basename(path), path = path })
  end)
end
function M.select(root, callback, force)
  root = root or M.root()
  if not force and M.selections[root] then callback(M.selections[root]); return end
  local targets = M.targets(root)
  if #targets == 1 and not force then
    M.selections[root] = targets[1]; callback(targets[1]); return
  end
  if #targets > 0 then
    vim.ui.select(targets, { prompt = "Executable target", format_item = function(item) return item.name end }, function(item)
      if item then M.selections[root] = item; callback(item) end
    end)
  else
    M.input_executable(root, callback)
  end
end
function M.arguments(callback)
  vim.ui.input({ prompt = 'Arguments (JSON array, e.g. ["--file", "a b.txt"]): ', default = "[]" }, function(value)
    if not value then return end
    local ok, args = pcall(vim.json.decode, value)
    if not ok or type(args) ~= "table" or not vim.islist(args) then notify("Expected a JSON array", vim.log.levels.ERROR); return end
    for _, arg in ipairs(args) do
      if type(arg) ~= "string" then notify("Arguments must be strings", vim.log.levels.ERROR); return end
    end
    callback(args)
  end)
end
local function run_target(root, target)
  local refreshed = M.refresh(root, target)
  if refreshed then
    target = refreshed
    if M.selections[root] then M.selections[root] = target end
  end
  if not M.is_executable(target.path) then
    notify("Executable not found: " .. target.path .. "; run :DevTarget", vim.log.levels.ERROR)
    return
  end
  M.arguments(function(args)
    vim.cmd("botright 12new")
    local ok, job = pcall(vim.fn.jobstart, vim.list_extend({ target.path }, args), { cwd = root, term = true })
    if not ok or job <= 0 then
      vim.cmd("silent! close")
      notify("Failed to start: " .. target.path, vim.log.levels.ERROR)
      return
    end
    vim.cmd.startinsert()
  end)
end
function M.run()
  local root = M.root()
  if #M.targets(root) > 0 or M.selections[root] then
    M.select(root, function(target)
      M.build(function() run_target(root, target) end, root)
    end)
  else
    M.build(function()
      M.select(root, function(target) run_target(root, target) end)
    end, root)
  end
end
-- Single translation unit, no CMakeLists.txt or Makefile required. The binary
-- goes to the cache dir so scratch files never litter the source tree.
local function cxx_compiler()
  for _, name in ipairs({ "clang++", "g++", "c++" }) do
    if vim.fn.executable(name) == 1 then return name end
  end
  return nil
end

function M.build_file(callback)
  local source = vim.api.nvim_buf_get_name(0)
  if source == "" or vim.fn.filereadable(source) ~= 1 then
    notify("DevFile needs a file that is saved on disk", vim.log.levels.ERROR); return nil
  end
  local compiler = cxx_compiler()
  if not compiler then
    notify("No C++ compiler on PATH (clang++, g++ or c++)", vim.log.levels.ERROR); return nil
  end
  local out = vim.fs.joinpath(vim.fn.stdpath("cache"), "dev", vim.fn.fnamemodify(source, ":t:r"))
  if vim.g.cxx_file_sanitize ~= false then
    -- a separate binary per mode, so a sanitized build never overwrites a plain
    -- one you are still attached to with :DevDebug
    out = out .. "-san"
  end
  vim.fn.mkdir(vim.fs.dirname(out), "p")
  local flags = vim.g.cxx_file_args or { "-std=c++20", "-g", "-Wall", "-Wextra" }
  flags = vim.deepcopy(flags)
  if vim.g.cxx_file_sanitize ~= false then
    vim.list_extend(flags, {
      "-fsanitize=address,undefined", "-fno-omit-frame-pointer", "-fno-sanitize-recover=all",
    })
  end
  local argv = vim.list_extend({ compiler, "-o", out }, flags)
  -- the sibling directory plus whatever the compilation database uses, so a
  -- single file from a real project still finds its own headers
  local seen = {}
  for _, dir in ipairs({ vim.fn.fnamemodify(source, ":h") }) do
    if not seen[dir] then seen[dir] = true; argv[#argv + 1] = "-I" .. dir end
  end
  for _, dir in ipairs(M.include_dirs(M.root()) or {}) do
    if not seen[dir] then seen[dir] = true; argv[#argv + 1] = "-I" .. dir end
  end
  argv[#argv + 1] = source
  -- Errors land in the same quickfix pipeline as a CMake build, so [q/]q work.
  M.execute(vim.fn.fnamemodify(source, ":h"), argv, function() callback(out) end)
  return out
end

-- Unlike :DevRun this takes arguments on the command line instead of prompting,
-- so a no-argument scratch run needs no interaction: :DevFile a b c
function M.file(run, args)
  M.build_file(function(out)
    if not run then return end
    vim.cmd("botright 12new")
    local argv = vim.list_extend({ out }, split_args(args or ""))
    local ok, job = pcall(vim.fn.jobstart, argv, { term = true })
    if not ok or job <= 0 then
      vim.cmd("silent! close")
      notify("Failed to start: " .. out, vim.log.levels.ERROR)
      return
    end
    vim.cmd.startinsert()
  end)
end

function M.setup()
  vim.api.nvim_create_user_command("DevConfigure", function(opts) M.configure(nil, nil, split_args(opts.args)) end, { nargs = "*" })
  vim.api.nvim_create_user_command("DevBuild", function() M.build() end, {})
  vim.api.nvim_create_user_command("DevRun", M.run, {})
  vim.api.nvim_create_user_command("DevTarget", function() M.select(nil, function() end, true) end, {})
  vim.api.nvim_create_user_command("DevStop", M.stop, {})
  vim.api.nvim_create_user_command("DevFile", function(opts) M.file(not opts.bang, opts.args) end,
    { bang = true, nargs = "*", desc = "Compile current file (and run it; :DevFile! builds only)" })
  vim.api.nvim_create_user_command("DevPreset", function()
    local root = M.root()
    local list = M.presets(root)
    if #list == 0 then
      notify("No CMakePresets.json in " .. root, vim.log.levels.WARN); return
    end
    vim.ui.select(list, {
      prompt = "CMake configure preset",
      format_item = function(p) return p.displayName .. "   " .. p.binaryDir end,
    }, function(p)
      if not p then return end
      M.preset_selection = M.preset_selection or {}
      M.preset_selection[root] = p.name
      notify("CMake preset: " .. p.name)
    end)
  end, { desc = "Pick a CMakePresets.json configure preset" })
  vim.api.nvim_create_user_command("DevSanitize", function()
    vim.g.cxx_file_sanitize = vim.g.cxx_file_sanitize == false
    notify("DevFile sanitizers (ASan+UBSan): " .. tostring(vim.g.cxx_file_sanitize ~= false))
  end, { desc = "Toggle AddressSanitizer/UndefinedBehaviorSanitizer for :DevFile" })
  vim.api.nvim_create_user_command("DevTest", function()
    local root = M.root()
    M.build(function() M.execute(root, { "ctest", "--test-dir", M.build_dir(root), "-C", M.build_type(), "--output-on-failure" }) end, root, true)
  end, {})
  for keys, command in pairs({
    ["<leader>pc"] = "DevConfigure", ["<leader>pb"] = "DevBuild", ["<leader>pr"] = "DevRun",
    ["<leader>pt"] = "DevTarget", ["<leader>ps"] = "DevStop", ["<leader>pT"] = "DevTest",
    ["<leader>pf"] = "DevFile", ["<leader>pp"] = "DevPreset",
    ["<F7>"] = "DevBuild", ["<F6>"] = "DevRun",
  }) do
    vim.keymap.set("n", keys, "<cmd>" .. command .. "<CR>", { desc = command })
  end
end
return M
