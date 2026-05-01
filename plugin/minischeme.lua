if vim.g.loaded_minischeme_nvim == 1 then
	return
end

vim.g.loaded_minischeme_nvim = 1

require("minischeme").setup({ load = false })
