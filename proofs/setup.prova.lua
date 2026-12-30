-- Proofs for scripts/uv-setup.sh and the steps in action.yml that run it.
--
-- Each proof runs one phase of the script with HOME set to a scratch directory and fakes first on
-- PATH; PATH is otherwise only the system directories, so the script sees no real toolchain.
--   python  prints "Python $FAKE_PYTHON_VERSION"
--   uv      prints "uv $FAKE_UV_VERSION (fake)"; installed in bin/ only when a proof asks
--   curl    records its arguments and prints an installer that, piped to sh, records that it ran
--           and puts a fake uv (version $FAKE_INSTALLED_UV) in $HOME/.local/bin
--
-- SETUP_SCRIPT points the suite at another copy of the script (to see a proof go red against a
-- broken version).

local SCRIPT = os.getenv("SETUP_SCRIPT") or (prova.root .. "/scripts/uv-setup.sh")
local D = "docs/design/setup.md#"

local FAKE_PYTHON = [=[#!/usr/bin/env bash
echo "python $*" >> "$FAKE_LOG"
echo "Python ${FAKE_PYTHON_VERSION:-3.12.4}"
]=]

local FAKE_UV = [=[#!/usr/bin/env bash
echo "uv $*" >> "$FAKE_LOG"
echo "uv ${FAKE_UV_VERSION:-0.5.11} (fake 2024-12-20)"
]=]

local FAKE_CURL = [=[#!/usr/bin/env bash
( IFS=$'\037'; printf 'curl\037%s\n' "$*" ) >> "$FAKE_LOG"
cat <<'INSTALLER'
echo "installer ran" >> "$FAKE_LOG"
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/uv" <<'UV'
#!/usr/bin/env bash
echo "installed-uv $*" >> "$FAKE_LOG"
echo "uv ${FAKE_INSTALLED_UV:-0.6.0} (installed)"
UV
chmod +x "$HOME/.local/bin/uv"
INSTALLER
]=]

local function lines(s)
  local out = {}
  for l in (s or ""):gmatch("[^\n]+") do out[#out + 1] = l end
  return out
end

local function split(s, sep)
  local out = {}
  for field in (s .. sep):gmatch("(.-)" .. sep) do out[#out + 1] = field end
  return out
end

local function exe(path, body)
  fs.write(path, body)
  shell.run({ "chmod", "+x", path }, { check = true })
end

-- A scratch HOME with the fakes on PATH. opts.uv: put a uv on PATH before the install.
local function world(t, opts)
  opts = opts or {}
  local root = t:tempdir(opts.name or "world")
  local w = { root = root, home = root .. "/home", bin = root .. "/bin", log = root .. "/fakes.log" }
  fs.mkdir(w.home)
  fs.mkdir(w.bin)
  exe(w.bin .. "/python", FAKE_PYTHON)
  exe(w.bin .. "/curl", FAKE_CURL)
  if opts.uv then exe(w.bin .. "/uv", FAKE_UV) end
  fs.write(w.log, "")
  local files = { output = root .. "/github_output", path = root .. "/github_path", env = root .. "/github_env" }

  -- Run one phase. env: INPUT_* and FAKE_* overrides.
  function w.run(phase, env)
    for _, f in pairs(files) do fs.write(f, "") end
    local e = {
      PATH = w.bin .. ":/usr/bin:/bin",
      HOME = w.home,
      GITHUB_OUTPUT = files.output,
      GITHUB_PATH = files.path,
      GITHUB_ENV = files.env,
      FAKE_LOG = w.log,
    }
    for k, v in pairs(env or {}) do e[k] = v end
    local r = shell.run({ "bash", SCRIPT, phase }, { cwd = w.home, env = e, merge_stderr = true, timeout = "30s" })
    local out = {}
    for _, l in ipairs(lines(fs.read(files.output))) do
      local k, v = l:match("^([%w_%-]+)=(.*)$")
      if k then out[k] = v end
    end
    return { code = r.code, log = r.stdout, out = out, output = fs.read(files.output),
      path = fs.read(files.path), env = fs.read(files.env) }
  end

  function w.calls()
    local out = {}
    for _, l in ipairs(lines(fs.read(w.log))) do out[#out + 1] = split(l, "\31") end
    return out
  end

  function w.curls()
    local out = {}
    for _, c in ipairs(w.calls()) do
      if c[1] == "curl" then out[#out + 1] = table.concat(c, " ", 2) end
    end
    return out
  end

  return w
end

local function opts(covers)
  return { requires = { "bash" }, covers = covers }
end

-- ── the steps ────────────────────────────────────────────────────────────────────────────────

prova.test("action.yml runs each step in order, under its condition", opts({ D .. "steps-wired" }), function(t)
  local action = fs.read(prova.root .. "/action.yml")
  local names = {}
  for name in action:gmatch("\n    %- name: ([^\n]+)") do names[#names + 1] = name end
  t:expect(table.concat(names, " | ")):equals(table.concat({
    "Setup Python", "Get Python version", "Cache UV installation", "Install UV", "Get UV version",
    "Cache UV cache directory", "Cache UV virtual environment", "Configure UV environment" }, " | "))

  local order = {}
  for phase in action:gmatch('scripts/uv%-setup%.sh" ([%a%-]+)') do order[#order + 1] = phase end
  t:expect(table.concat(order, " ")):equals("python-version install uv-version configure")

  for run in action:gmatch("run: ([^\n]+)") do
    t:expect(run, "a run line interpolates an expression"):never():contains("${{")
  end
  t:expect(action, "no multi-line run block"):never():contains("run: |")
  t:expect(action):contains("- name: Setup Python\n      if: inputs.python-version != ''")
  t:expect(action):contains("INPUT_VERSION: ${{ inputs.version }}\n      run: bash \"${GITHUB_ACTION_PATH}/scripts/uv-setup.sh\" install")
end)

-- ── the python version ───────────────────────────────────────────────────────────────────────

prova.test("python-version is what python --version prints, without the prefix", opts({ D .. "python-version-output" }), function(t)
  local w = world(t)
  local r = w.run("python-version", { FAKE_PYTHON_VERSION = "3.11.9" })
  t:expect(r.code, r.log):equals(0)
  t:expect(r.output):equals("version=3.11.9\n")
end)

-- ── installing uv ────────────────────────────────────────────────────────────────────────────

prova.test("uv already on PATH: nothing is installed", opts({ D .. "uv-kept-when-present" }), function(t)
  local w = world(t, { uv = true })
  local r = w.run("install", { INPUT_VERSION = "latest" })
  t:expect(r.code, r.log):equals(0)
  t:expect(#w.curls(), "curl was run"):equals(0)
  t:expect(fs.exists(w.home .. "/.local/bin/uv")):is_false()
  t:expect(r.path):equals("")
end)

prova.test("uv absent, version latest: the latest installer, then ~/.local/bin on PATH", opts({ D .. "uv-installed-when-absent" }), function(t)
  local w = world(t)
  local r = w.run("install", { INPUT_VERSION = "latest" })
  t:expect(r.code, r.log):equals(0)
  local curls = w.curls()
  t:expect(#curls):equals(1)
  t:expect(curls[1]):equals("-LsSf https://astral.sh/uv/install.sh")
  t:expect(fs.read(w.log), "the installer was piped to sh"):contains("installer ran")
  t:expect(w.home .. "/.local/bin/uv"):is_file()
  t:expect(r.path):equals(w.home .. "/.local/bin\n")
end)

prova.test("uv absent, no version given: latest is the default", opts({ D .. "uv-installed-when-absent" }), function(t)
  local w = world(t)
  local r = w.run("install", {})
  t:expect(r.code, r.log):equals(0)
  t:expect(w.curls()[1]):equals("-LsSf https://astral.sh/uv/install.sh")
end)

prova.test("uv absent, a pinned version: that version's installer", opts({ D .. "uv-installed-when-absent" }), function(t)
  local w = world(t)
  local r = w.run("install", { INPUT_VERSION = "0.5.11" })
  t:expect(r.code, r.log):equals(0)
  t:expect(w.curls()[1]):equals("-LsSf https://astral.sh/uv/0.5.11/install.sh")
  t:expect(r.path):equals(w.home .. "/.local/bin\n")
end)

prova.test("a version shaped like shell code is never run", opts({ D .. "version-is-data" }), function(t)
  local w = world(t)
  local marker = w.root .. "/pwned"
  local v = "1\" ; touch " .. marker .. " ; \"$(touch " .. marker .. ")"
  w.run("install", { INPUT_VERSION = v })
  t:expect(fs.exists(marker), "the version ran as shell code"):is_false()
  t:expect(w.curls()[1]):equals("-LsSf https://astral.sh/uv/" .. v .. "/install.sh")
end)

-- ── the uv version ───────────────────────────────────────────────────────────────────────────

prova.test("version is what uv --version prints, without the prefix", opts({ D .. "uv-version-output" }), function(t)
  local w = world(t, { uv = true })
  local r = w.run("uv-version", { FAKE_UV_VERSION = "0.4.30" })
  t:expect(r.code, r.log):equals(0)
  t:expect(r.output):equals("version=0.4.30\n")
end)

prova.test("the uv just installed in ~/.local/bin is the one reported", opts({ D .. "uv-version-output" }), function(t)
  -- uv absent, so the install step puts one in ~/.local/bin; then a different uv lands on PATH
  -- (as a later tool might put one there). The installed one is looked up first.
  local w2 = world(t, { name = "installed" })
  t:expect(w2.run("install", { FAKE_INSTALLED_UV = "0.6.1" }).code):equals(0)
  exe(w2.bin .. "/uv", FAKE_UV)
  local r = w2.run("uv-version", { FAKE_UV_VERSION = "0.1.0", FAKE_INSTALLED_UV = "0.6.1" })
  t:expect(r.code, r.log):equals(0)
  t:expect(r.output):equals("version=0.6.1\n")
end)

-- ── the environment ──────────────────────────────────────────────────────────────────────────

prova.test("UV_IN_PROJECT=true is set for later steps", opts({ D .. "uv-in-project" }), function(t)
  local w = world(t)
  local r = w.run("configure", {})
  t:expect(r.code, r.log):equals(0)
  t:expect(r.env):equals("UV_IN_PROJECT=true\n")
  t:expect(r.output):equals("")
end)
