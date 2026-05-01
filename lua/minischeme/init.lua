local M = {}
local state = {
	active_file = nil,
	active_name = nil,
	initialized = false,
	internal_colorscheme = false,
	hex_preview_ns = vim.api.nvim_create_namespace("minischeme.hex_preview"),
	hex_preview_cache = {},
	cursorline_match_ids = {},
}

local style_keys = {
	bold = true,
	italic = true,
	underline = true,
	undercurl = true,
	strikethrough = true,
	reverse = true,
	standout = true,
	nocombine = true,
}

local function decode_inline_value(value)
	value = vim.trim(value or "")

	if value == "" or value == "{}" then
		return {}
	end
	if value == "[]" then
		return {}
	end
	if value == "true" then
		return true
	end
	if value == "false" then
		return false
	end
	if value == "null" or value == "nil" then
		return nil
	end

	if value:match("^#?%x%x%x%x%x%x$") then
		return value
	end

	if tonumber(value) ~= nil then
		return tonumber(value)
	end

	if value:match('^".*"$') or value:match("^'.*'$") then
		return value:sub(2, -2)
	end

	if value:sub(1, 1) == "{" or value:sub(1, 1) == "[" then
		local jsonish = value:gsub("([%{%[,]%s*)([%w_@%.%-]+)%s*:", '%1"%2":')
		local ok, decoded = pcall(vim.json.decode, jsonish)
		if ok then
			return decoded
		end
	end

	return value
end

local function decode_simple_yaml(text)
	local decoded = {}
	local stack = {
		{ indent = -1, node = decoded },
	}

	for _, raw_line in ipairs(vim.split(text, "\n", { plain = true })) do
		local line = raw_line:gsub("%s+$", "")
		if line == "" or line:match("^%s*#") then
			goto continue
		end

		local indent_text, key, inline = line:match("^(%s*)([^:][^:]*)%:%s*(.-)%s*$")
		local indent = #(indent_text or line:match("^(%s*)") or "")
		while #stack > 1 and indent <= stack[#stack].indent do
			table.remove(stack)
		end

		local parent = stack[#stack].node

		if key then
			key = vim.trim(key)

			if inline == "" or inline == "{}" or inline == "{" then
				parent[key] = {}
				stack[#stack + 1] = { indent = indent, node = parent[key] }
			elseif inline == "}" then
				parent[key] = {}
			else
				parent[key] = decode_inline_value(inline)
			end
		else
			local bare = vim.trim(line)
			if indent > 0 and style_keys[bare] then
				parent[bare] = true
			end
		end

		::continue::
	end

	return decoded
end

local function normalize_section(value)
	if type(value) == "table" then
		return value
	end
	return {}
end

local function is_hex_color(value)
	return type(value) == "string" and (value:match("^#%x%x%x%x%x%x$") ~= nil or value:match("^%x%x%x%x%x%x$") ~= nil)
end

local function normalize_hex_color(value)
	if not is_hex_color(value) then
		return value
	end
	if value:sub(1, 1) == "#" then
		return value
	end
	return "#" .. value
end

local function contrast_color(value)
	value = normalize_hex_color(value)

	local red = tonumber(value:sub(2, 3), 16) or 0
	local green = tonumber(value:sub(4, 5), 16) or 0
	local blue = tonumber(value:sub(6, 7), 16) or 0

	local relative_luminance = (0.2126 * ((red / 255) ^ 2.2))
		+ (0.7152 * ((green / 255) ^ 2.2))
		+ (0.0722 * ((blue / 255) ^ 2.2))

	local contrast_with_black = (relative_luminance + 0.05) / 0.05
	local contrast_with_white = 1.05 / (relative_luminance + 0.05)

	if contrast_with_black >= contrast_with_white then
		return "#000000"
	end

	return "#ffffff"
end

local function hex_preview_group(value)
	value = normalize_hex_color(value)
	local group = "MiniSchemeHexPreview_" .. value:sub(2)

	if not state.hex_preview_cache[group] then
		vim.api.nvim_set_hl(0, group, {
			fg = contrast_color(value),
			bg = value,
			nocombine = true,
		})
		state.hex_preview_cache[group] = true
	end

	return group
end

local refresh_cursorline_preview

local function set_hex_preview_extmark(bufnr, row, start_col, end_col, group)
	vim.api.nvim_buf_set_extmark(bufnr, state.hex_preview_ns, row, start_col, {
		end_row = row,
		end_col = end_col,
		hl_group = group,
		priority = 4096,
	})
end

local function refresh_hex_preview(bufnr)
	if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
		return
	end

	local line_count = vim.api.nvim_buf_line_count(bufnr)
	vim.api.nvim_buf_clear_namespace(bufnr, state.hex_preview_ns, 0, -1)

	if line_count == 0 then
		return
	end

	local lines = vim.api.nvim_buf_get_lines(bufnr, 0, line_count, false)
	for row, line in ipairs(lines) do
		local start = 1
		while true do
			local s_idx, e_idx = line:find("#%x%x%x%x%x%x", start)
			if not s_idx then
				break
			end

			local hex = line:sub(s_idx, e_idx)
			set_hex_preview_extmark(bufnr, row - 1, s_idx - 1, e_idx, hex_preview_group(hex))

			start = e_idx + 1
		end
	end

	local filename = vim.api.nvim_buf_get_name(bufnr):lower()
	local filetype = vim.bo[bufnr].filetype
	if filetype ~= "yaml" and filetype ~= "yml" and not filename:match("%.ya?ml$") then
		for _, winid in ipairs(vim.fn.win_findbuf(bufnr)) do
			refresh_cursorline_preview(winid)
		end
		return
	end

	local palette_entries = {}
	local in_palette = false
	local palette_indent = 0

	for row, line in ipairs(lines) do
		local indent_text, key, inline = line:match("^(%s*)([^:][^:]*)%:%s*(.-)%s*$")
		if key then
			local indent = #indent_text
			key = vim.trim(key)

			if indent == 0 and (key == "palette" or key == "pallette") then
				in_palette = true
				palette_indent = indent
			elseif in_palette and indent > palette_indent then
				local name = key
				local decoded = decode_inline_value(inline)
				if is_hex_color(decoded) then
					palette_entries[#palette_entries + 1] = {
						name = name,
						color = normalize_hex_color(decoded),
						defined_row = row - 1,
					}
				end
			elseif in_palette and indent <= palette_indent then
				in_palette = false
			end
		elseif in_palette and line:match("^%S") then
			in_palette = false
		end
	end

	local function is_name_char(char)
		return char ~= "" and char:match("[%w_%-%.]") ~= nil
	end

	for _, entry in ipairs(palette_entries) do
		local group = hex_preview_group(entry.color)
		for row = entry.defined_row + 1, line_count - 1 do
			local line = lines[row + 1]
			local start = 1
			while true do
				local s_idx, e_idx = line:find(entry.name, start, true)
				if not s_idx then
					break
				end

				local prev_char = s_idx > 1 and line:sub(s_idx - 1, s_idx - 1) or ""
				local next_char = e_idx < #line and line:sub(e_idx + 1, e_idx + 1) or ""
				if not is_name_char(prev_char) and not is_name_char(next_char) then
					set_hex_preview_extmark(bufnr, row, s_idx - 1, e_idx, group)
				end

				start = e_idx + 1
			end
		end
	end

	for _, winid in ipairs(vim.fn.win_findbuf(bufnr)) do
		refresh_cursorline_preview(winid)
	end
end

local function refresh_all_hex_previews()
	for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
		refresh_hex_preview(bufnr)
	end
end

local function get_palette_map(spec)
	local palette = {}

	if type(spec.palette) == "table" then
		palette = vim.tbl_extend("force", palette, spec.palette)
	end
	if type(spec.pallette) == "table" then
		palette = vim.tbl_extend("force", palette, spec.pallette)
	end

	return palette
end

local function resolve_palette_color(value, palette, seen)
	if type(value) ~= "string" then
		return value
	end
	if is_hex_color(value) then
		return normalize_hex_color(value)
	end
	if type(palette) ~= "table" or palette[value] == nil then
		return value
	end

	seen = seen or {}
	if seen[value] then
		return value
	end
	seen[value] = true

	return resolve_palette_color(palette[value], palette, seen)
end

local function parse_style_string(value)
	if type(value) ~= "string" then
		return nil
	end

	local parsed = {}
	local found = false
	for item in value:gmatch("[^+,%s]+") do
		if not style_keys[item] then
			return nil
		end
		parsed[item] = true
		found = true
	end

	if not found then
		return nil
	end

	return parsed
end

local function normalize_defaults(value, palette)
	local defaults = {
		fg = "#ffffff",
		bg = "#000000",
	}

	if type(value) ~= "table" then
		return defaults
	end

	local fg = resolve_palette_color(value.fg, palette)
	local bg = resolve_palette_color(value.bg, palette)
	local sp = resolve_palette_color(value.sp, palette)

	if is_hex_color(fg) then
		defaults.fg = normalize_hex_color(fg)
	end
	if is_hex_color(bg) then
		defaults.bg = normalize_hex_color(bg)
	end
	if is_hex_color(sp) then
		defaults.sp = normalize_hex_color(sp)
	end

	return defaults
end

local function resolve_terminal_cursor_color(spec, defaults, palette)
	local value = nil

	if type(spec) == "table" then
		value = spec.terminal_cursor or spec.cursor

		if value == nil and type(spec.defaults) == "table" then
			value = spec.defaults.terminal_cursor or spec.defaults.cursor
		end
	end

	value = resolve_palette_color(value, palette)
	if is_hex_color(value) then
		return normalize_hex_color(value)
	end

	return defaults.fg
end

local function clear_cursorline_preview(winid)
	local match_ids = state.cursorline_match_ids[winid]
	state.cursorline_match_ids[winid] = nil

	if not match_ids then
		return
	end
	if vim.fn.win_id2win(winid) == 0 then
		return
	end

	for _, match_id in ipairs(match_ids) do
		pcall(vim.fn.matchdelete, match_id, winid)
	end
end

refresh_cursorline_preview = function(winid)
	winid = winid or vim.api.nvim_get_current_win()
	clear_cursorline_preview(winid)

	if vim.fn.win_id2win(winid) == 0 then
		return
	end
	if not vim.wo[winid].cursorline then
		return
	end

	local bufnr = vim.api.nvim_win_get_buf(winid)
	if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
		return
	end

	local row = vim.api.nvim_win_get_cursor(winid)[1] - 1
	local extmarks = vim.api.nvim_buf_get_extmarks(bufnr, state.hex_preview_ns, { row, 0 }, { row, -1 }, {
		details = true,
		overlap = true,
		type = "highlight",
	})

	if #extmarks == 0 then
		return
	end

	local match_ids = {}
	for _, extmark in ipairs(extmarks) do
		local start_col = extmark[3]
		local details = extmark[4] or {}
		local end_col = details.end_col
		local group = details.hl_group
		local length = type(end_col) == "number" and (end_col - start_col) or 0

		if type(group) == "string" and length > 0 then
			local match_id = vim.fn.matchaddpos(group, { { row + 1, start_col + 1, length } }, 100000, -1, {
				window = winid,
			})
			if type(match_id) == "number" and match_id > 0 then
				match_ids[#match_ids + 1] = match_id
			end
		end
	end

	if #match_ids > 0 then
		state.cursorline_match_ids[winid] = match_ids
	end
end

local function build_default_highlights(defaults)
	local fg = defaults.fg
	local bg = defaults.bg
	local spec = { fg = fg, bg = bg, ctermfg = 15, ctermbg = 0 }

	return {
		Normal = vim.deepcopy(spec),
		NormalNC = vim.deepcopy(spec),
		NormalFloat = vim.deepcopy(spec),
		FloatBorder = vim.deepcopy(spec),
		SignColumn = vim.deepcopy(spec),
		EndOfBuffer = vim.deepcopy(spec),
		LineNr = vim.deepcopy(spec),
		CursorLineNr = vim.tbl_extend("force", vim.deepcopy(spec), { bold = true }),
		StatusLine = vim.deepcopy(spec),
		StatusLineNC = vim.deepcopy(spec),
		VertSplit = vim.deepcopy(spec),
		WinSeparator = vim.deepcopy(spec),
		Comment = vim.deepcopy(spec),
		Constant = vim.deepcopy(spec),
		String = vim.deepcopy(spec),
		Character = vim.deepcopy(spec),
		Number = vim.deepcopy(spec),
		Boolean = vim.deepcopy(spec),
		Identifier = vim.deepcopy(spec),
		Function = vim.deepcopy(spec),
		Statement = vim.deepcopy(spec),
		Keyword = vim.deepcopy(spec),
		Type = vim.deepcopy(spec),
		PreProc = vim.deepcopy(spec),
		Special = vim.deepcopy(spec),
		Error = vim.deepcopy(spec),
		Todo = vim.deepcopy(spec),
		Visual = vim.deepcopy(spec),
		Pmenu = vim.deepcopy(spec),
		PmenuSel = vim.deepcopy(spec),
		Search = vim.deepcopy(spec),
		IncSearch = vim.deepcopy(spec),
	}
end

local function normalize_highlight_opts(value, defaults, palette, group_name)
	local opts = {}

	if type(value) == "string" then
		local resolved = resolve_palette_color(value, palette)
		if is_hex_color(resolved) then
			opts.fg = normalize_hex_color(resolved)
			return opts
		end

		local styles = parse_style_string(value)
		if styles then
			for key in pairs(styles) do
				opts[key] = true
			end
		end
		return opts
	end

	if type(value) ~= "table" then
		return opts
	end

	for key, item in pairs(value) do
		if key == "fg" or key == "bg" or key == "sp" then
			local resolved = resolve_palette_color(item, palette)
			opts[key] = normalize_hex_color(resolved)
		elseif style_keys[key] then
			if type(item) == "table" then
				opts[key] = true
			elseif item == nil then
				opts[key] = true
			elseif type(item) == "boolean" then
				opts[key] = item
			elseif type(item) == "string" then
				opts[key] = item ~= "false"
			else
				opts[key] = true
			end
		else
			opts[key] = item
		end
	end

	-- CursorLine-style groups should tint the line background without
	-- repainting the text foreground.
	if group_name == "CursorLine" or group_name == "CursorColumn" then
		opts.fg = nil
	end

	return opts
end

local function set_terminal_cursor_color(color)
	if not is_hex_color(color) then
		return
	end

	if vim.fn.has("nvim-0.10") == 1 then
		vim.api.nvim_ui_send(("\027]12;%s\027\\"):format(normalize_hex_color(color)))
	end
end

local function refresh_document_colors()
	local ok, document_color = pcall(require, "vim.lsp.document_color")
	if not ok or type(document_color) ~= "table" then
		return
	end

	if document_color.is_enabled == nil or document_color.enable == nil then
		return
	end

	if not document_color.is_enabled() then
		return
	end

	local function refresh_buffer(bufnr)
		if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
			return
		end

		document_color.enable(true, { bufnr = bufnr }, {})
	end

	-- Refresh once immediately for already-active providers, then again on the
	-- next tick so colorschemes loaded during BufEnter still reattach cleanly.
	for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
		refresh_buffer(bufnr)
	end

	vim.schedule(function()
		for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
			refresh_buffer(bufnr)
		end
	end)
end

local function load_yaml(path)
	local lines = vim.fn.readfile(path)
	local text = table.concat(lines, "\n")

	local ok_builtin, decoded = pcall(vim.fn.yaml_decode, text)
	if ok_builtin then
		return decoded
	end

	return decode_simple_yaml(text)
end

local function ensure_parent_dir(path)
	local dir = vim.fn.fnamemodify(path, ":h")
	vim.fn.mkdir(dir, "p")
end

local function derive_theme_name(path)
	return vim.fn.fnamemodify(path, ":t:r")
end

local function wrapper_contents(name, yaml_path)
	return table.concat({
		(string.format('require("minischeme").load_file(%q, %q)', yaml_path, name)),
		"",
	}, "\n")
end

local function ensure_loader(path, name)
	local lua_path = vim.fn.fnamemodify(path, ":h") .. "/" .. name .. ".lua"
	local contents = wrapper_contents(name, path)

	if vim.fn.filereadable(lua_path) == 1 then
		local ok_read, existing = pcall(vim.fn.readfile, lua_path)
		if ok_read and table.concat(existing, "\n") == contents:gsub("\n$", "") then
			return true
		end
	end

	local ok, err = pcall(vim.fn.writefile, vim.split(contents, "\n", { plain = true }), lua_path)
	if not ok then
		vim.notify("minischeme: failed to create " .. lua_path .. ": " .. tostring(err), vim.log.levels.ERROR)
		return false
	end

	return true
end

local function ensure_yaml(path, name)
	ensure_parent_dir(path)

	if vim.fn.filereadable(path) == 0 then
		local ok, err = pcall(vim.fn.writefile, {
			"pallette:",
			'  foreground: "#ffffff"',
			'  background: "#000000"',
			"defaults:",
			"  fg: foreground",
			"  bg: background",
			"highlights:",
			"captures:",
			"links:",
		}, path)

		if not ok then
			vim.notify("minischeme: failed to create " .. path .. ": " .. tostring(err), vim.log.levels.ERROR)
			return false
		end
	end

	return ensure_loader(path, name or derive_theme_name(path))
end

local function migrate_legacy_theme(path)
	local config_dir = vim.fn.stdpath("config")
	local legacy = config_dir .. "/minimal-colors.yaml"

	if path == legacy or vim.fn.filereadable(path) == 1 or vim.fn.filereadable(legacy) == 0 then
		return
	end

	ensure_parent_dir(path)

	local ok_read, lines = pcall(vim.fn.readfile, legacy)
	if not ok_read then
		return
	end

	local ok_write = pcall(vim.fn.writefile, lines, path)
	if not ok_write then
		vim.notify("minischeme: failed to migrate " .. legacy .. " to " .. path, vim.log.levels.WARN)
	end
end

local function apply(spec, colors_name)
	vim.o.background = "dark"
	vim.o.termguicolors = true
	vim.cmd("highlight clear")

	local palette = get_palette_map(spec)
	local defaults = normalize_defaults(spec.defaults, palette)
	local terminal_cursor = resolve_terminal_cursor_color(spec, defaults, palette)

	if spec.inherits then
		state.internal_colorscheme = true
		vim.cmd.colorscheme(spec.inherits)
		state.internal_colorscheme = false
	elseif vim.g.syntax_on then
		-- Restore Vim's default syntax highlight links after `highlight clear`
		-- so a standalone YAML theme still colors syntax groups.
		vim.cmd("syntax reset")
	end

	for group, opts in pairs(build_default_highlights(defaults)) do
		vim.api.nvim_set_hl(0, group, opts)
	end

	for group, value in pairs(normalize_section(spec.highlights)) do
		vim.api.nvim_set_hl(0, group, normalize_highlight_opts(value, defaults, palette, group))
	end

	for capture, value in pairs(normalize_section(spec.captures)) do
		vim.api.nvim_set_hl(0, capture, normalize_highlight_opts(value, defaults, palette, capture))
	end

	for from, to in pairs(normalize_section(spec.links)) do
		vim.api.nvim_set_hl(0, from, { link = to })
	end

	set_terminal_cursor_color(terminal_cursor)
	refresh_document_colors()
	refresh_all_hex_previews()

	if colors_name then
		vim.g.colors_name = colors_name
	end
end

local function default_theme_path()
	return vim.fn.stdpath("config") .. "/colors/minimal-colors.yaml"
end

local function colors_theme_path(name)
	return vim.fn.stdpath("config") .. "/colors/" .. name .. ".yaml"
end

local function normalize_theme_path(path)
	if path == nil or path == "" then
		return default_theme_path()
	end

	path = vim.fn.expand(path)

	if path:match("^/") or path:match("^%a:[/\\]") then
		return path
	end

	if path:find("/") or path:find("\\") then
		return vim.fn.fnamemodify(path, ":p")
	end

	local filename = path
	if not filename:match("%.ya?ml$") then
		filename = filename .. ".yaml"
	end

	return vim.fn.stdpath("config") .. "/colors/" .. filename
end

local function canonical_theme_path(path, name)
	path = normalize_theme_path(path)

	local theme_name = name or derive_theme_name(path)
	local preferred = colors_theme_path(theme_name)
	local config_dir = vim.fn.stdpath("config")
	local root_yaml = config_dir .. "/" .. theme_name .. ".yaml"

	if path == root_yaml and vim.fn.filereadable(preferred) == 1 then
		return preferred
	end

	return path
end

function M.load_file(path, name)
	path = canonical_theme_path(path, name)
	local theme_name = name or derive_theme_name(path)

	if not ensure_yaml(path, theme_name) then
		return
	end

	local ok, spec = pcall(load_yaml, path)
	if not ok then
		vim.notify("minischeme: failed to parse " .. path, vim.log.levels.ERROR)
		return
	end

	state.active_file = path
	state.active_name = theme_name
	apply(spec, theme_name)
end

function M.setup(opts)
	opts = opts or {}
	local path = canonical_theme_path(opts.file, opts.name)
	local name = opts.name or derive_theme_name(path)

	state.active_file = path
	state.active_name = name

	local function reload_active()
		if not state.active_file then
			vim.notify("minischeme: no active YAML theme configured", vim.log.levels.WARN)
			return
		end
		M.load_file(state.active_file, state.active_name)
	end

	local function ensure_active()
		if not state.active_file then
			vim.notify("minischeme: no active YAML theme configured", vim.log.levels.WARN)
			return false
		end

		migrate_legacy_theme(state.active_file)

		if not ensure_yaml(state.active_file, state.active_name) then
			return false
		end

		return true
	end

	if opts.ensure then
		ensure_active()
	end

	if opts.load == true then
		if not ensure_active() then
			return
		end
		reload_active()
	end

	if not state.initialized then
		vim.api.nvim_create_autocmd("BufEnter", {
			callback = function(event)
				refresh_hex_preview(event.buf)
			end,
			desc = "Refresh minischeme hex color previews on buffer entry",
		})

		vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "WinEnter" }, {
			callback = function()
				refresh_cursorline_preview()
			end,
			desc = "Refresh minischeme cursorline hex preview overrides",
		})

		vim.api.nvim_create_autocmd("WinLeave", {
			callback = function()
				clear_cursorline_preview(vim.api.nvim_get_current_win())
			end,
			desc = "Clear minischeme cursorline hex preview overrides",
		})

		vim.api.nvim_create_user_command("MiniSchemeInit", function(command_opts)
			local requested = command_opts.args ~= "" and command_opts.args or state.active_file
			if not requested then
				requested = default_theme_path()
			end

			state.active_file = canonical_theme_path(requested)
			state.active_name = derive_theme_name(state.active_file)

			if ensure_active() then
				vim.notify("minischeme: initialized " .. state.active_file, vim.log.levels.INFO)
			end
		end, {
			desc = "Create the active minischeme YAML file and colorscheme loader",
			nargs = "?",
		})

		vim.api.nvim_create_user_command("MiniSchemeReload", reload_active, {
			desc = "Reload the active minischeme YAML file",
		})

		vim.api.nvim_create_autocmd("ColorScheme", {
			callback = function()
				state.hex_preview_cache = {}
				refresh_all_hex_previews()

				if state.internal_colorscheme then
					return
				end
				if not state.active_file or vim.g.colors_name == state.active_name then
					return
				end
				reload_active()
			end,
			desc = "Reapply the active minischeme after base colorscheme changes",
		})

		state.initialized = true
	end
end

return M
