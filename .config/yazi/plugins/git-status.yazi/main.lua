local M = {}

local start = ya.sync(function(state, hide)
	local cwd = tostring(cx.active.current.cwd)
	state.request = (state.request or 0) + 1
	if hide then
		ya.emit("linemode", { "none" })
		return
	end
	state.tab, state.mode = cx.tabs.idx, cx.active.pref.linemode
	return cwd, state.request
end)

local finish = ya.sync(function(state, cwd, request, marks)
	if request ~= state.request or cwd ~= tostring(cx.active.current.cwd) then
		return
	end
	if state.tab ~= cx.tabs.idx or state.mode ~= cx.active.pref.linemode then
		return
	end
	state.cwd, state.marks = cwd, marks or {}
	if marks then
		ya.emit("linemode", { "git_status" })
	else
		ya.notify({ title = "Git status", content = "Cannot read this working tree", level = "warn", timeout = 3 })
	end
	ui.render()
end)

local function git(cwd, args)
	local output = Command("git"):cwd(cwd):arg({ "--no-optional-locks", "-c", "core.fsmonitor=false" })
		:arg(args):env("GIT_NO_LAZY_FETCH", "1"):output()
	return output and output.status.success and output.stdout
end

function M:entry(job)
	local cwd, request = start(job.args[1] == "hide")
	if not cwd then
		return
	end
	local prefix = cwd:sub(1, 1) == "/" and git(cwd, { "rev-parse", "--show-prefix" })
	local status = prefix and git(cwd, { "status", "--porcelain=v1", "-z", "--no-renames", "-unormal", "--", "." })
	if not status then
		return finish(cwd, request)
	end
	prefix = prefix:gsub("\n$", "")
	local marks = {}
	for entry in status:gmatch("[^%z]+") do
		if entry:sub(4, 3 + #prefix) == prefix then
			local path = entry:sub(4 + #prefix)
			local name = path:match("^[^/]+")
			if name then
				local key = cwd:gsub("/$", "") .. "/" .. name
				marks[key] = name == path and entry:sub(1, 2):gsub(" ", ".") or "**"
			end
		end
	end
	finish(cwd, request, marks)
end

function M:setup()
	local state = self
	function Linemode:git_status()
		if state.cwd == tostring(cx.active.current.cwd) then
			return state.marks[tostring(self._file.url)] or ""
		end
		return ""
	end
end

return M
