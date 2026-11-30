-- parrot.nvim: tradução/reescrita de LaTeX com IA via OpenRouter.
-- Requer a variável de ambiente OPENROUTER_API_KEY.
-- Troque o modelo ativo com :PrtModel (fica salvo entre sessões).

-- Customize aqui: modelos disponíveis no :PrtModel (ids do OpenRouter)
local models = {
	"anthropic/claude-sonnet-4",
	"google/gemini-2.5-pro",
	"openai/gpt-4.1",
}

-- Customize aqui: prompts reutilizáveis (:'<,'>PrtRewrite <Nome> / PrtAppend <Nome>)
local prompts = {
	AcademicEn = table.concat({
		"Translate the selected Portuguese text into publication-grade academic English.",
		"Preserve all LaTeX commands, environments, math ($...$, \\begin{equation}),",
		"citations (\\cite{...}), labels, and references (\\ref{...}) untouched.",
		"Return ONLY the translated LaTeX text, with no markdown fences or explanations.",
	}, " "),
	PolishEn = "Improve academic clarity, conciseness, and flow. Preserve all LaTeX syntax untouched. Return ONLY the revised LaTeX.",
}

return {
	"frankroeder/parrot.nvim",
	cmd = { "PrtModel", "PrtProvider", "PrtStatus", "PrtChatNew", "PrtChatToggle", "PrtRewrite", "PrtAppend", "PrtPrepend", "PrtRetry", "PrtEdit" },
	keys = {
		{ "<leader>lt", ":<C-u>'<,'>PrtRewrite AcademicEn<cr>", mode = "v", desc = "LaTeX: traduzir para EN acadêmico" },
		{ "<leader>la", ":<C-u>'<,'>PrtAppend AcademicEn<cr>", mode = "v", desc = "LaTeX: anexar tradução EN abaixo" },
		{ "<leader>lr", ":<C-u>'<,'>PrtRewrite<cr>", mode = "v", desc = "LaTeX: reescrever com prompt livre" },
	},
	config = function()
		require("parrot").setup({
			providers = {
				openrouter = {
					name = "openrouter",
					api_key = os.getenv("OPENROUTER_API_KEY"),
					endpoint = "https://openrouter.ai/api/v1/chat/completions",
					-- Identifica o app no painel do OpenRouter (substitui os headers padrão)
					headers = function(self)
						return {
							["Content-Type"] = "application/json",
							["Authorization"] = "Bearer " .. self.api_key,
							["HTTP-Referer"] = "https://github.com/ViniMelloeMuller/Nvim-config",
							["X-Title"] = "nvim-parrot-latex",
						}
					end,
					models = models,
				},
			},
			prompts = prompts,
		})
	end,
}
