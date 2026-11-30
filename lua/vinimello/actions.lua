-- Filetype-aware actions bound to <leader>b (build) and <leader>o (open)

local M = {}

local is_windows = (vim.loop.os_uname().sysname == "Windows_NT") or (vim.fn.has("win32") == 1)

local is_mac = vim.loop.os_uname().sysname == "Darwin"

local function notify(msg, level)
	vim.notify(msg, level or vim.log.levels.INFO, { title = "vinimello" })
end

-- Runs `cmd` in a floating terminal that stays open so build errors can be read
local function run_in_float(cmd, cwd)
	vim.cmd(("FloatermNew --autoclose=never --cwd=%s %s"):format(vim.fn.fnameescape(cwd), cmd))
end

-- Build command per filetype; `file` and `out` are already shell-escaped
local builders = {
	c = function(file, out)
		return ("gcc %s -o %s"):format(file, out)
	end,
	cpp = function(file, out)
		return ("g++ -std=c++17 %s -o %s"):format(file, out)
	end,
	go = function()
		return "go build ./..."
	end,
	rust = function()
		return "cargo build"
	end,
}

function M.build()
	local buf = vim.api.nvim_get_current_buf()
	local ft = vim.bo[buf].filetype

	if ft == "tex" or ft == "plaintex" then
		if #vim.lsp.get_clients({ bufnr = buf, name = "texlab" }) == 0 then
			return notify("texlab não está ativo neste buffer", vim.log.levels.ERROR)
		end
		return vim.cmd("LspTexlabBuild")
	end

	vim.cmd("silent! update")
	local file = vim.api.nvim_buf_get_name(buf)
	local dir = vim.fs.dirname(file)

	-- A Makefile in the project takes priority over the per-filetype default
	local makefile_root = vim.fs.root(buf, { "Makefile", "makefile", "GNUmakefile" })
	if makefile_root then
		return run_in_float("make", makefile_root)
	end

	local builder = builders[ft]
	if not builder then
		return notify(("Nenhum build configurado para filetype '%s'"):format(ft), vim.log.levels.WARN)
	end

	local out = vim.fn.fnamemodify(file, ":t:r") .. (is_windows and ".exe" or "")
	run_in_float(builder(vim.fn.shellescape(vim.fn.fnamemodify(file, ":t")), vim.fn.shellescape(out)), dir)
end

-- Parses `% !TEX root = ...` from the first 10 lines of `buf`, if present
local function latex_root_file(buf)
	local file = vim.api.nvim_buf_get_name(buf)
	local dir = file ~= "" and vim.fs.dirname(file) or vim.fn.getcwd()
	for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, 10, false)) do
		local root = line:match("^%s*%%%s*!TEX%s+root%s*=%s*(.-)%s*$")
		if root and root ~= "" then
			return vim.fs.normalize(vim.fs.joinpath(dir, root))
		end
	end
	return nil
end

-- Opens `path` in Skim (macOS) or with the system default opener
local function open_path(path)
	if is_mac and vim.fn.isdirectory("/Applications/Skim.app") == 1 and path:match("%.pdf$") then
		vim.system({ "open", "-a", "Skim", path })
		return
	end
	local _, err = vim.ui.open(path)
	if err then
		notify(err, vim.log.levels.ERROR)
	end
end

-- Opens `target` using the OS default application (cross-platform)
local function open_system_default(target)
	local cmd, err = vim.ui.open(target)
	if err then
		return notify(err, vim.log.levels.ERROR)
	end
	local rv = cmd and cmd:wait(1000) or nil
	if cmd and rv and rv.code ~= 0 and rv.code ~= 124 then
		local detail = vim.trim(rv.stderr or "")
		notify(
			detail ~= "" and detail or ("Falha ao abrir '%s' (código %d)"):format(target, rv.code),
			vim.log.levels.ERROR
		)
	end
end

-- Candidate PDFs for a LaTeX buffer, most specific first
local function latex_pdf_candidates(buf)
	local file = vim.api.nvim_buf_get_name(buf)
	local dir = vim.fs.dirname(file)
	local candidates = {}

	local root = latex_root_file(buf)
	if root then
		table.insert(candidates, (root:gsub("%.tex$", "") .. ".pdf"))
	end

	table.insert(candidates, (file:gsub("%.tex$", "") .. ".pdf"))
	table.insert(candidates, vim.fs.joinpath(dir, "main.pdf"))
	return vim.fn.uniq(candidates)
end

local openers = {
	tex = function(buf)
		local candidates = latex_pdf_candidates(buf)
		for _, pdf in ipairs(candidates) do
			if vim.uv.fs_stat(pdf) then
				return open_path(pdf)
			end
		end
		notify("PDF não encontrado (compile com <leader>b). Procurado em:\n" .. table.concat(candidates, "\n"), vim.log.levels.ERROR)
	end,
	html = function(buf)
		open_path(vim.api.nvim_buf_get_name(buf))
	end,
}
openers.plaintex = openers.tex

function M.open()
	local buf = vim.api.nvim_get_current_buf()
	local ft = vim.bo[buf].filetype
	local opener = openers[ft]
	if not opener then
		return notify(("Nenhuma ação de abrir configurada para filetype '%s'"):format(ft), vim.log.levels.WARN)
	end
	opener(buf)
end

local tex_path_cmds = {
	includegraphics = { kind = "image" },
	includesvg = { kind = "image" },
	includepdf = { kind = "image" },
	includestandalone = { kind = "image" },
	overpic = { kind = "image" },
	input = { kind = "tex" },
	include = { kind = "tex" },
	subfile = { kind = "tex" },
	bibliography = { kind = "bib" },
	addbibresource = { kind = "bib" },
	lstinputlisting = { kind = "file" },
	verbatiminput = { kind = "file" },
	url = { kind = "url" },
	href = { kind = "url", skip_second = true },
	import = { kind = "tex", join_two = true },
	subimport = { kind = "tex", join_two = true },
}

local image_extensions = {
	".png", ".jpg", ".jpeg", ".pdf", ".svg", ".webp", ".eps",
	".tif", ".tiff", ".gif", ".bmp", ".mps",
	".PNG", ".JPG", ".JPEG", ".PDF",
	".tex", ".bib",
}

local extensions_by_kind = {
	tex = vim.list_extend({ ".tex" }, vim.tbl_filter(function(ext) return ext ~= ".tex" end, image_extensions)),
	bib = { ".bib", ".tex" },
}

local function is_url(target)
	-- Require at least 2 scheme characters so Windows drive letters (C:\...) are not treated as schemes
	return target:match("^%a[%w+.-]+:") ~= nil
end

local function is_abs_path(norm_path)
	return vim.startswith(norm_path, "/") or norm_path:match("^%a:/") ~= nil
end

local function strip_outer_delimiters(text)
	local s = vim.trim(text or "")
	while s ~= "" do
		local stripped
		if s:match("^%b{}$") then
			stripped = vim.trim(s:sub(2, -2))
		elseif (s:sub(1, 1) == '"' and s:sub(-1) == '"') or (s:sub(1, 1) == "'" and s:sub(-1) == "'") then
			stripped = vim.trim(s:sub(2, -2))
		end
		if not stripped then
			break
		end
		s = stripped
	end
	return s
end

local function strip_tex_comment(line)
	local i = 1
	while i <= #line do
		local pos = line:find("[\\%%]", i)
		if not pos then
			break
		end
		if line:sub(pos, pos) == "\\" then
			i = pos + 2
		else
			return line:sub(1, pos - 1)
		end
	end
	return line
end

local function read_tex_lines(path)
	local norm = vim.fs.normalize(path)
	for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_loaded(bufnr) then
			local name = vim.api.nvim_buf_get_name(bufnr)
			if name ~= "" and vim.fs.normalize(name) == norm then
				return vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
			end
		end
	end
	local f = io.open(path, "r")
	if not f then
		return nil
	end
	local lines = {}
	for line in f:lines() do
		table.insert(lines, line)
	end
	f:close()
	return lines
end

local function append_unique_dir(list, seen, dir)
	if not dir or dir == "" then
		return
	end
	local norm = vim.fs.normalize(dir)
	if not seen[norm] then
		seen[norm] = true
		table.insert(list, norm)
	end
end

local function collect_graphics_paths(lines, base_dirs, out, seen)
	if not lines then
		return
	end
	local stripped = {}
	for _, line in ipairs(lines) do
		table.insert(stripped, strip_tex_comment(line))
	end
	local text = table.concat(stripped, "\n")
	for outer in text:gmatch("\\graphicspath%s*(%b{})") do
		for inner in outer:sub(2, -2):gmatch("%b{}") do
			local gdir = vim.trim(inner:sub(2, -2))
			if gdir ~= "" then
				local gnorm = vim.fs.normalize(gdir)
				if is_abs_path(gnorm) then
					append_unique_dir(out, seen, gnorm)
				else
					for _, base in ipairs(base_dirs) do
						append_unique_dir(out, seen, vim.fs.joinpath(base, gnorm))
					end
				end
			end
		end
	end
end

local function latex_search_dirs(buf)
	local buf_file = vim.api.nvim_buf_get_name(buf)
	local buf_dir = buf_file ~= "" and vim.fs.dirname(buf_file) or nil
	local root_file = latex_root_file(buf)
	local root_dir = root_file and vim.fs.dirname(root_file) or nil
	local project_root = vim.fs.root(buf, { ".latexmkrc", "latexmkrc", "main.tex", ".git" })

	local base_dirs, seen = {}, {}
	append_unique_dir(base_dirs, seen, buf_dir)
	append_unique_dir(base_dirs, seen, root_dir)
	append_unique_dir(base_dirs, seen, project_root)
	append_unique_dir(base_dirs, seen, vim.fn.getcwd())

	local search_dirs = vim.list_extend({}, base_dirs)
	local buf_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
	collect_graphics_paths(buf_lines, base_dirs, search_dirs, seen)

	local norm_buf = buf_file ~= "" and vim.fs.normalize(buf_file) or nil
	if root_file and root_file ~= norm_buf then
		collect_graphics_paths(read_tex_lines(root_file), { root_dir }, search_dirs, seen)
	end

	if project_root then
		local main_tex = vim.fs.normalize(vim.fs.joinpath(project_root, "main.tex"))
		if main_tex ~= norm_buf and main_tex ~= root_file and vim.uv.fs_stat(main_tex) then
			collect_graphics_paths(read_tex_lines(main_tex), { project_root }, search_dirs, seen)
		end
	end

	return search_dirs
end

local function stat_file(path, want_dir)
	local st = vim.uv.fs_stat(path)
	if not st then
		return nil
	end
	if want_dir then
		return st.type == "directory" and path or nil
	end
	return st.type ~= "directory" and path or nil
end

local function resolve_tex_target(buf, raw_target, kind)
	local target = strip_outer_delimiters(raw_target)
	if target == "" then
		return nil, nil, {}
	end

	if target:match("^file://") then
		target = vim.uri_to_fname(target)
	elseif is_url(target) then
		return target, "url", {}
	end

	local norm = vim.fs.normalize(target)
	local dirs = is_abs_path(norm) and { "" } or latex_search_dirs(buf)
	local exts = extensions_by_kind[kind] or image_extensions

	local function probe(ext, want_dir)
		for _, dir in ipairs(dirs) do
			local base = dir == "" and norm or vim.fs.normalize(vim.fs.joinpath(dir, norm))
			local candidate = ext == "" and base or (base .. ext)
			local found = stat_file(candidate, want_dir)
			if found then
				return found
			end
		end
	end

	local found = probe("", false)
	if found then
		return found, "file", dirs
	end

	for _, ext in ipairs(exts) do
		if not vim.endswith(norm, ext) then
			found = probe(ext, false)
			if found then
				return found, "file", dirs
			end
		end
	end

	found = probe("", true)
	if found then
		return found, "dir", dirs
	end

	return nil, nil, dirs
end

local function skip_ws(line, pos)
	local _, e = line:find("^%s*", pos)
	return (e or pos - 1) + 1
end

local function has_odd_backslashes(line, pos)
	local count = 0
	local i = pos - 1
	while i >= 1 and line:sub(i, i) == "\\" do
		count = count + 1
		i = i - 1
	end
	return count % 2 == 1
end

local function skip_balanced_groups(line, pos, open_ch, close_ch, once)
	while line:sub(pos, pos) == open_ch do
		local _, oe = line:find("^%b" .. open_ch .. close_ch, pos)
		if not oe then
			break
		end
		pos = skip_ws(line, oe + 1)
		if once then
			break
		end
	end
	return pos
end

local function parse_cmd_arg(line, cmd_end, spec)
	local pos = skip_ws(line, cmd_end + 1)
	pos = skip_balanced_groups(line, pos, "<", ">", true)
	pos = skip_balanced_groups(line, pos, "[", "]", false)

	local a1s, a1e = line:find("^%b{}", pos)
	if not a1s then
		return nil
	end

	local span_end = a1e
	local arg = vim.trim(line:sub(a1s + 1, a1e - 1))
	if not (spec.join_two or spec.skip_second) then
		return arg, span_end
	end

	local pos2 = skip_ws(line, a1e + 1)
	local a2s, a2e = line:find("^%b{}", pos2)
	if not a2s then
		return arg, span_end
	end

	span_end = a2e
	if spec.join_two then
		local arg2 = vim.trim(line:sub(a2s + 1, a2e - 1))
		arg = vim.fs.joinpath(strip_outer_delimiters(arg), strip_outer_delimiters(arg2))
	end
	return arg, span_end
end

local function find_cmd_arg_at_cursor(line, col1)
	local i = 1
	while i <= #line do
		local s, e, cmd = line:find("\\([%a]+)%*?", i)
		if not s then
			break
		end
		local spec = not has_odd_backslashes(line, s) and tex_path_cmds[cmd] or nil
		if spec then
			local arg, span_end = parse_cmd_arg(line, e, spec)
			if arg and col1 >= s and col1 <= span_end then
				return arg, spec.kind
			end
		end
		i = e + 1
	end
	return nil
end

local function find_inner_braces_at_cursor(line, col1)
	local stack = {}
	local i = 1
	while i <= #line do
		local ch = line:sub(i, i)
		if ch == "\\" then
			i = i + 2
		elseif ch == "{" then
			table.insert(stack, i)
			i = i + 1
		elseif ch == "}" then
			local open_pos = table.remove(stack)
			if open_pos and open_pos <= col1 and col1 <= i then
				return vim.trim(line:sub(open_pos + 1, i - 1))
			end
			i = i + 1
		else
			i = i + 1
		end
	end
	return nil
end

local function fallback_cfile_target()
	local ok, urls = pcall(vim.ui._get_urls)
	if ok and type(urls) == "table" then
		for _, url in ipairs(urls) do
			if url ~= "" then
				return strip_outer_delimiters(url)
			end
		end
	end
	local cfile = vim._with({ go = { isfname = vim.o.isfname .. ",@-@" } }, function()
		return vim.fn.expand("<cfile>")
	end)
	return strip_outer_delimiters(cfile)
end

local function notify_not_found(target, dirs)
	local searched = (#dirs > 0) and ("\nProcurado em:\n" .. table.concat(dirs, "\n")) or ""
	notify(("Arquivo ou URL não encontrado: '%s'%s"):format(strip_outer_delimiters(target), searched), vim.log.levels.WARN)
end

local function open_or_notify(buf, target, kind)
	local resolved, _, dirs = resolve_tex_target(buf, target, kind)
	if resolved then
		open_system_default(resolved)
		return true
	end
	notify_not_found(target, dirs)
	return false
end

--- Opens the selected or under-cursor LaTeX path/image/URL with the OS default handler.
---@param mode "n"|"x"
function M.open_tex_target(mode)
	local buf = vim.api.nvim_get_current_buf()

	if mode == "x" then
		local lines = vim.fn.getregion(vim.fn.getpos("."), vim.fn.getpos("v"), { type = vim.fn.mode() })
		vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
		local target = table.concat(vim.iter(lines):map(vim.trim):totable())
		if strip_outer_delimiters(target) == "" then
			return notify("Nenhum caminho ou URL selecionado", vim.log.levels.WARN)
		end
		return open_or_notify(buf, target)
	end

	local line = vim.api.nvim_get_current_line()
	local col1 = vim.api.nvim_win_get_cursor(0)[2] + 1

	local cmd_arg, kind = find_cmd_arg_at_cursor(line, col1)
	if cmd_arg and strip_outer_delimiters(cmd_arg) ~= "" then
		local resolved, _, dirs = resolve_tex_target(buf, cmd_arg, kind)
		if resolved then
			return open_system_default(resolved)
		end
		if cmd_arg:find(",") then
			local cfile = fallback_cfile_target()
			if cfile ~= "" then
				return open_or_notify(buf, cfile, kind)
			end
		end
		return notify_not_found(cmd_arg, dirs)
	end

	local inner = find_inner_braces_at_cursor(line, col1)
	if inner and strip_outer_delimiters(inner) ~= "" then
		local resolved = resolve_tex_target(buf, inner)
		if resolved then
			return open_system_default(resolved)
		end
	end

	local cfile = fallback_cfile_target()
	if cfile == "" then
		return notify("Nenhum caminho ou URL sob o cursor", vim.log.levels.WARN)
	end
	open_or_notify(buf, cfile)
end

return M
