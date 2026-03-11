-- Maze 100 levels - LÖVE2D (900x600)

local W, H = 900, 600

-- Directions: 1=up,2=right,3=down,4=left
local DIRS = {
  { dx = 0, dy = -1, wall = "u", opp = "d" },
  { dx = 1, dy = 0, wall = "r", opp = "l" },
  { dx = 0, dy = 1, wall = "d", opp = "u" },
  { dx = -1, dy = 0, wall = "l", opp = "r" },
}

local game = {
  level = 1,
  maxLevel = 100,
  mode = "play", -- play | levelSelect
  status = "playing", -- playing | cleared | finished
  time = 0,
  best = {}, -- best time per level
}

local maze = {
  cols = 15,
  rows = 10,
  cell = 40,
  ox = 0,
  oy = 0,
  grid = {},
  entry = { x = 1, y = 1 },
  exit = { x = 1, y = 1 },
}

local player = {
  cx = 1, cy = 1, -- cell coords
  x = 0, y = 0,  -- pixel center
  r = 10,
  speed = 260,   -- px/s
  tx = 0, ty = 0,-- target pixel center
  moving = false,
  face = 2,      -- 1=up,2=right,3=down,4=left
  img = nil,
  iw = 0,
  ih = 0,
}

local function clamp(v, a, b)
  if v < a then return a end
  if v > b then return b end
  return v
end

local function lerp(a, b, t)
  return a + (b - a) * t
end

local function hsvToRgb(h, s, v)
  h = (h % 1) * 6
  local c = v * s
  local x = c * (1 - math.abs((h % 2) - 1))
  local m = v - c
  local r, g, b
  if h < 1 then r, g, b = c, x, 0
  elseif h < 2 then r, g, b = x, c, 0
  elseif h < 3 then r, g, b = 0, c, x
  elseif h < 4 then r, g, b = 0, x, c
  elseif h < 5 then r, g, b = x, 0, c
  else r, g, b = c, 0, x end
  return r + m, g + m, b + m
end

local function buildPatternShader()
  local ok, shader = pcall(love.graphics.newShader, [[
    extern vec2 uResolution;
    extern vec4 uC1;
    extern vec4 uC2;
    extern vec4 uC3;
    extern vec2 uSeed;   // deterministic per level
    extern number uStyle; // 0..3

    float hash(vec2 p) {
      return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
    }

    float hash1(float x) {
      return fract(sin(x) * 43758.5453123);
    }

    float noise(vec2 p) {
      vec2 i = floor(p);
      vec2 f = fract(p);
      float a = hash(i);
      float b = hash(i + vec2(1.0, 0.0));
      float c = hash(i + vec2(0.0, 1.0));
      float d = hash(i + vec2(1.0, 1.0));
      vec2 u = f * f * (3.0 - 2.0 * f);
      return mix(a, b, u.x) + (c - a) * u.y * (1.0 - u.x) + (d - b) * u.x * u.y;
    }

    float stripe(vec2 p, float freq, float angle) {
      float ca = cos(angle), sa = sin(angle);
      vec2 r = vec2(ca * p.x - sa * p.y, sa * p.x + ca * p.y);
      return 0.5 + 0.5 * sin(r.x * freq);
    }

    float checker(vec2 p, float freq) {
      vec2 q = floor(p * freq);
      return mod(q.x + q.y, 2.0);
    }

    float dots(vec2 p, float freq) {
      vec2 q = fract(p * freq) - 0.5;
      float d = length(q);
      return smoothstep(0.30, 0.18, d);
    }

    vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
      vec4 m = Texel(tex, tc);
      float mask = m.a;
      if (mask <= 0.001) return vec4(0.0);

      vec2 uv = sc / uResolution;
      vec2 p = uv * vec2(uResolution.x / 40.0, uResolution.y / 40.0);
      p += uSeed * 10.0;

      float st = floor(uStyle + 0.5);
      float v;
      if (st < 0.5) {
        // diagonal stripes + subtle noise
        float ang = 0.6 + uSeed.x * 2.4;
        v = stripe(p, 6.0 + uSeed.y * 8.0, ang);
        v = mix(v, noise(p * 1.7), 0.25);
      } else if (st < 1.5) {
        // checker + grain
        v = checker(p + noise(p) * 0.2, 2.0 + uSeed.x * 3.0);
        v = mix(v, noise(p * 2.5), 0.18);
      } else if (st < 2.5) {
        // dots pattern
        v = dots(p + vec2(noise(p), noise(p + 7.3)) * 0.25, 2.5 + uSeed.y * 4.0);
        v = mix(v, noise(p * 3.0), 0.22);
      } else {
        // wood-ish rings
        vec2 c = p - (floor(p) + 0.5);
        float r = length(c) + noise(p * 1.2) * 0.35;
        v = 0.5 + 0.5 * sin((r * (10.0 + uSeed.x * 12.0)) + uSeed.y * 6.283);
        v = mix(v, noise(p * 2.0), 0.15);
      }

      float edge = smoothstep(0.35, 1.0, mask); // soften edges a bit
      vec3 c12 = mix(uC1.rgb, uC2.rgb, smoothstep(0.25, 0.75, v));
      vec3 col = mix(c12, uC3.rgb, smoothstep(0.75, 1.0, v));

      // small shading variation to avoid flat look
      float g = 0.85 + 0.25 * noise(p * 4.0 + uSeed * 3.0);
      col *= g;

      return vec4(col, mask * edge);
    }
  ]])
  if not ok then return nil end
  return shader
end

local function buildBackgroundShader()
  local ok, shader = pcall(love.graphics.newShader, [[
    extern vec2 uResolution;
    extern number uTime;
    extern vec3 uA;
    extern vec3 uB;
    extern vec3 uC;
    extern vec2 uSeed;

    float hash(vec2 p) {
      return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
    }

    float noise(vec2 p) {
      vec2 i = floor(p);
      vec2 f = fract(p);
      float a = hash(i);
      float b = hash(i + vec2(1.0, 0.0));
      float c = hash(i + vec2(0.0, 1.0));
      float d = hash(i + vec2(1.0, 1.0));
      vec2 u = f * f * (3.0 - 2.0 * f);
      return mix(a, b, u.x) + (c - a) * u.y * (1.0 - u.x) + (d - b) * u.x * u.y;
    }

    float fbm(vec2 p) {
      float v = 0.0;
      float a = 0.55;
      for (int i = 0; i < 4; i++) {
        v += a * noise(p);
        p = p * 2.02 + vec2(17.3, 9.2);
        a *= 0.5;
      }
      return v;
    }

    vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
      vec2 uv = sc / uResolution;
      float t = uTime * 0.08;

      // soft gradient base
      vec3 base = mix(uA, uB, smoothstep(0.05, 0.95, uv.y));
      base = mix(base, uC, smoothstep(0.0, 1.0, uv.x));

      // moving blobs
      vec2 p = (uv - 0.5) * vec2(uResolution.x / uResolution.y, 1.0);
      p *= 2.0;
      p += uSeed * 0.6;
      float n = fbm(p * 1.6 + vec2(t * 2.0, -t * 1.4));
      float n2 = fbm(p * 3.1 + vec2(-t * 1.1, t * 1.7));
      float glow = smoothstep(0.45, 0.95, n);
      float glow2 = smoothstep(0.55, 0.98, n2);

      vec3 col = base;
      col += (uB * 0.35 + uC * 0.25) * glow;
      col += (uA * 0.25 + uC * 0.35) * glow2;

      // gentle vignette to keep focus
      float d = distance(uv, vec2(0.5, 0.52));
      col *= (1.0 - smoothstep(0.35, 0.95, d) * 0.35);

      return vec4(col, 1.0);
    }
  ]])
  if not ok then return nil end
  return shader
end

local function setLevelStyle(level)
  -- deterministic per level (same level => same style)
  local rng = love.math.newRandomGenerator(level * 7919 + 104729)
  -- build a 3-color palette per level
  local h1 = rng:random()
  local h2 = (h1 + 0.08 + rng:random() * 0.22) % 1
  local h3 = (h1 + 0.45 + rng:random() * 0.18) % 1
  local r1, g1, b1 = hsvToRgb(h1, 0.55 + rng:random() * 0.35, 0.55 + rng:random() * 0.35)
  local r2, g2, b2 = hsvToRgb(h2, 0.55 + rng:random() * 0.35, 0.75 + rng:random() * 0.22)
  local r3, g3, b3 = hsvToRgb(h3, 0.35 + rng:random() * 0.25, 0.92)
  maze.pattern = {
    c1 = { r1, g1, b1, 1 },
    c2 = { r2, g2, b2, 1 },
    c3 = { r3, g3, b3, 1 },
    seed = { rng:random(), rng:random() },
    style = (level - 1) % 4,
  }
  -- background palette (brighter, lively but not neon)
  local br1, bg1, bb1 = hsvToRgb((h1 + 0.62) % 1, 0.35, 0.22 + rng:random() * 0.15)
  local br2, bg2, bb2 = hsvToRgb((h2 + 0.12) % 1, 0.35, 0.28 + rng:random() * 0.18)
  local br3, bg3, bb3 = hsvToRgb((h3 + 0.08) % 1, 0.25, 0.26 + rng:random() * 0.18)
  maze.bg = {
    a = { br1, bg1, bb1 },
    b = { br2, bg2, bb2 },
    c = { br3, bg3, bb3 },
    seed = { maze.pattern.seed[1], maze.pattern.seed[2] },
  }
  -- make walls visibly thicker; allow mild variation
  maze.wallWidth = 4 + ((level - 1) % 4) * 1
end

local function shuffle(t)
  for i = #t, 2, -1 do
    local j = love.math.random(i)
    t[i], t[j] = t[j], t[i]
  end
  return t
end

local function cellToPixelCenter(cx, cy)
  local x = maze.ox + (cx - 0.5) * maze.cell
  local y = maze.oy + (cy - 0.5) * maze.cell
  return x, y
end

local function inBounds(x, y)
  return x >= 1 and x <= maze.cols and y >= 1 and y <= maze.rows
end

local function getCell(x, y)
  return maze.grid[(y - 1) * maze.cols + x]
end

local function initGrid()
  maze.grid = {}
  for y = 1, maze.rows do
    for x = 1, maze.cols do
      maze.grid[(y - 1) * maze.cols + x] = {
        x = x, y = y,
        visited = false,
        u = true, r = true, d = true, l = true, -- walls present
      }
    end
  end
end

-- Recursive backtracker (iterative stack) perfect maze generator
local function carveMaze()
  initGrid()
  local stack = {}
  local startX = love.math.random(1, maze.cols)
  local startY = love.math.random(1, maze.rows)
  local current = getCell(startX, startY)
  current.visited = true
  stack[#stack + 1] = current

  while #stack > 0 do
    current = stack[#stack]
    local options = {}
    for i = 1, 4 do
      local d = DIRS[i]
      local nx, ny = current.x + d.dx, current.y + d.dy
      if inBounds(nx, ny) then
        local n = getCell(nx, ny)
        if not n.visited then
          options[#options + 1] = { dir = d, n = n }
        end
      end
    end

    if #options == 0 then
      stack[#stack] = nil
    else
      local pick = options[love.math.random(1, #options)]
      local d, n = pick.dir, pick.n
      current[d.wall] = false
      n[d.opp] = false
      n.visited = true
      stack[#stack + 1] = n
    end
  end
end

local function pickEntryExit()
  -- entry on left edge, exit on right edge (one opening each)
  local ey = love.math.random(1, maze.rows)
  local xy = love.math.random(1, maze.rows)
  maze.entry = { x = 1, y = ey }
  maze.exit = { x = maze.cols, y = xy }

  local ecell = getCell(maze.entry.x, maze.entry.y)
  local xcell = getCell(maze.exit.x, maze.exit.y)
  ecell.l = false
  xcell.r = false
end

local function applyDifficulty(level)
  -- difficulty 1..100: strictly increase grid size (monotonic) and fit 900x600
  level = clamp(level, 1, game.maxLevel)

  local t = (level - 1) / (game.maxLevel - 1) -- 0..1

  -- monotonic target grid sizes (bigger => harder)
  local minCols, maxCols = 12, 60
  local minRows, maxRows = 8, 40
  local cols = math.floor(lerp(minCols, maxCols, t) + 0.5)
  local rows = math.floor(lerp(minRows, maxRows, t) + 0.5)

  -- keep room for HUD (top) and controls text (bottom)
  local sideMargin = 40
  local topMargin = 60
  local bottomMargin = 50
  local availW = W - sideMargin
  local availH = H - topMargin - bottomMargin

  local cellX = math.floor(availW / cols)
  local cellY = math.floor(availH / rows)
  maze.cell = clamp(math.min(cellX, cellY), 12, 80)

  maze.cols = cols
  maze.rows = rows

  local gridW = maze.cols * maze.cell
  local gridH = maze.rows * maze.cell
  maze.ox = math.floor((W - gridW) / 2)
  maze.oy = math.floor(topMargin + (availH - gridH) / 2)
end

local function startLevel(level)
  game.level = clamp(level, 1, game.maxLevel)
  game.mode = "play"
  game.status = "playing"
  game.time = 0

  applyDifficulty(game.level)
  setLevelStyle(game.level)
  carveMaze()
  pickEntryExit()

  -- rebuild wall mask canvas for this level
  if maze.wallCanvas then
    love.graphics.push("all")
    love.graphics.setCanvas(maze.wallCanvas)
    love.graphics.clear(0, 0, 0, 0)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.setLineWidth(maze.wallWidth or 5)
    love.graphics.setLineJoin("miter")
    love.graphics.setLineStyle("rough")

    for y = 1, maze.rows do
      for x = 1, maze.cols do
        local c = getCell(x, y)
        local x0 = maze.ox + (x - 1) * maze.cell
        local y0 = maze.oy + (y - 1) * maze.cell
        local x1 = x0 + maze.cell
        local y1 = y0 + maze.cell

        if c.u then love.graphics.line(x0, y0, x1, y0) end
        if c.r then love.graphics.line(x1, y0, x1, y1) end
        if c.d then love.graphics.line(x0, y1, x1, y1) end
        if c.l then love.graphics.line(x0, y0, x0, y1) end
      end
    end

    love.graphics.setCanvas()
    love.graphics.pop()
  end

  player.cx, player.cy = maze.entry.x, maze.entry.y
  player.x, player.y = cellToPixelCenter(player.cx, player.cy)
  player.tx, player.ty = player.x, player.y
  player.moving = false
  player.face = 2
end

local function canMoveFrom(cx, cy, dirIndex)
  local c = getCell(cx, cy)
  local d = DIRS[dirIndex]
  if c[d.wall] then return false end
  local nx, ny = cx + d.dx, cy + d.dy
  -- allow stepping outside only through entry/exit openings
  if inBounds(nx, ny) then return true end
  if cx == 1 and cy == maze.entry.y and d.wall == "l" then return true end
  if cx == maze.cols and cy == maze.exit.y and d.wall == "r" then return true end
  return false
end

local function attemptMove(dirIndex)
  if game.status ~= "playing" then return end
  if player.moving then return end

  if not canMoveFrom(player.cx, player.cy, dirIndex) then return end

  local d = DIRS[dirIndex]
  local nx, ny = player.cx + d.dx, player.cy + d.dy
  if not inBounds(nx, ny) then
    -- leaving maze through the exit means clear
    if player.cx == maze.cols and player.cy == maze.exit.y and d.wall == "r" then
      game.status = (game.level >= game.maxLevel) and "finished" or "cleared"
      local best = game.best[game.level]
      if not best or game.time < best then game.best[game.level] = game.time end
    end
    return
  end

  player.cx, player.cy = nx, ny
  player.tx, player.ty = cellToPixelCenter(player.cx, player.cy)
  player.moving = true
  player.face = dirIndex
end

local function updatePlayer(dt)
  if not player.moving then return end
  local dx, dy = player.tx - player.x, player.ty - player.y
  local dist = math.sqrt(dx * dx + dy * dy)
  if dist < 0.001 then
    player.x, player.y = player.tx, player.ty
    player.moving = false
    return
  end
  local step = player.speed * dt
  if step >= dist then
    player.x, player.y = player.tx, player.ty
    player.moving = false
  else
    player.x = player.x + dx / dist * step
    player.y = player.y + dy / dist * step
  end
end

local function formatTime(t)
  local s = math.floor(t)
  local ms = math.floor((t - s) * 1000)
  return string.format("%d.%03d", s, ms)
end

local function drawMaze()
  -- thick walls + patterned texture (shader on a wall mask canvas)
  if maze.wallCanvas and maze.patternShader and maze.pattern then
    love.graphics.setShader(maze.patternShader)
    maze.patternShader:send("uResolution", { W, H })
    maze.patternShader:send("uC1", maze.pattern.c1)
    maze.patternShader:send("uC2", maze.pattern.c2)
    maze.patternShader:send("uC3", maze.pattern.c3)
    maze.patternShader:send("uSeed", maze.pattern.seed)
    maze.patternShader:send("uStyle", maze.pattern.style)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(maze.wallCanvas, 0, 0)
    love.graphics.setShader()
  else
    -- fallback: just thick colored walls
    local wc = (maze.pattern and maze.pattern.c2) or { 1, 1, 1, 1 }
    love.graphics.setColor(wc[1], wc[2], wc[3], wc[4])
    love.graphics.setLineWidth(maze.wallWidth or 5)
    love.graphics.setLineJoin("miter")
    love.graphics.setLineStyle("rough")

    for y = 1, maze.rows do
      for x = 1, maze.cols do
        local c = getCell(x, y)
        local x0 = maze.ox + (x - 1) * maze.cell
        local y0 = maze.oy + (y - 1) * maze.cell
        local x1 = x0 + maze.cell
        local y1 = y0 + maze.cell

        if c.u then love.graphics.line(x0, y0, x1, y0) end
        if c.r then love.graphics.line(x1, y0, x1, y1) end
        if c.d then love.graphics.line(x0, y1, x1, y1) end
        if c.l then love.graphics.line(x0, y0, x0, y1) end
      end
    end
  end

  -- entry / exit highlight
  local ex, ey = maze.entry.x, maze.entry.y
  local xx, xy = maze.exit.x, maze.exit.y
  local ex0 = maze.ox + (ex - 1) * maze.cell
  local ey0 = maze.oy + (ey - 1) * maze.cell
  local xx0 = maze.ox + (xx - 1) * maze.cell
  local xy0 = maze.oy + (xy - 1) * maze.cell

  love.graphics.setColor(0.2, 0.9, 0.4, 0.18)
  love.graphics.rectangle("fill", ex0 + 2, ey0 + 2, maze.cell - 4, maze.cell - 4)
  love.graphics.setColor(0.9, 0.3, 0.2, 0.18)
  love.graphics.rectangle("fill", xx0 + 2, xy0 + 2, maze.cell - 4, maze.cell - 4)
end

local function drawPlayer()
  if player.img then
    local pad = 0.16
    local target = maze.cell * (1 - pad)
    local scale = math.min(target / player.iw, target / player.ih)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(player.img, player.x, player.y, 0, scale, scale, player.iw / 2, player.ih / 2)
    return
  end

  -- fallback: simple circle
  love.graphics.setColor(0.35, 0.65, 1.0, 1)
  love.graphics.circle("fill", player.x, player.y, clamp(maze.cell * 0.18, 6, 14))
end

local function drawLevelSelect()
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.printf("Select Level (1 - 100)", 0, 14, W, "center")

  local gridCols, gridRows = 10, 10
  local marginX, marginTop, marginBottom = 40, 60, 70
  local gap = 6
  local cellW = math.floor((W - marginX * 2 - gap * (gridCols - 1)) / gridCols)
  local cellH = math.floor((H - marginTop - marginBottom - gap * (gridRows - 1)) / gridRows)
  local size = math.min(cellW, cellH)
  local gridW = gridCols * size + gap * (gridCols - 1)
  local gridH = gridRows * size + gap * (gridRows - 1)
  local ox = math.floor((W - gridW) / 2)
  local oy = marginTop

  local mx, my = love.mouse.getPosition()

  for i = 1, 100 do
    local idx = i - 1
    local gx = idx % gridCols
    local gy = math.floor(idx / gridCols)
    local x = ox + gx * (size + gap)
    local y = oy + gy * (size + gap)
    local hovered = mx >= x and mx <= x + size and my >= y and my <= y + size
    local cleared = game.best[i] ~= nil
    local isCurrent = (i == game.level)

    if cleared then
      love.graphics.setColor(0.2, 0.8, 0.45, hovered and 0.35 or 0.22)
    else
      love.graphics.setColor(1, 1, 1, hovered and 0.14 or 0.08)
    end
    love.graphics.rectangle("fill", x, y, size, size, 6, 6)

    if isCurrent then
      love.graphics.setColor(0.35, 0.65, 1.0, 0.9)
      love.graphics.setLineWidth(3)
      love.graphics.rectangle("line", x, y, size, size, 6, 6)
    else
      love.graphics.setColor(1, 1, 1, 0.22)
      love.graphics.setLineWidth(1)
      love.graphics.rectangle("line", x, y, size, size, 6, 6)
    end

    love.graphics.setColor(1, 1, 1, 0.95)
    love.graphics.printf(tostring(i), x, y + math.floor(size * 0.28), size, "center")

    if cleared then
      love.graphics.setColor(1, 1, 1, 0.75)
      love.graphics.printf(formatTime(game.best[i]), x, y + math.floor(size * 0.62), size, "center")
    end
  end

  love.graphics.setColor(1, 1, 1, 0.85)
  love.graphics.printf("Mouse: click level   Keyboard: Esc/Tab return   From game: press Tab to open", 0, H - 28, W, "center")
end

local function drawHUD()
  if game.mode ~= "play" then return end
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.print(("Level %d/%d  Time %s"):format(game.level, game.maxLevel, formatTime(game.time)), 12, 10)

  local best = game.best[game.level]
  if best then
    love.graphics.setColor(1, 1, 1, 0.85)
    love.graphics.print(("Best %s"):format(formatTime(best)), 12, 30)
  end

  love.graphics.setColor(1, 1, 1, 0.85)
  local mazeBottom = maze.oy + maze.rows * maze.cell
  local x = maze.ox
  local y = math.floor(mazeBottom + 6)
  y = clamp(y, 0, H - 22)
  love.graphics.print("Move: WASD / Arrow Keys   Restart: Space   Next: Enter   Level Select: Tab", x, y)

  if game.status == "cleared" then
    love.graphics.setColor(0, 0, 0, 0.55)
    love.graphics.rectangle("fill", 0, 0, W, H)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.printf(("Cleared!  Time %s\nPress Enter for next level"):format(formatTime(game.time)), 0, H * 0.42, W, "center")
  elseif game.status == "finished" then
    love.graphics.setColor(0, 0, 0, 0.55)
    love.graphics.rectangle("fill", 0, 0, W, H)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.printf(("All 100 levels cleared!\nFinal time %s\nPress Space to replay from Level 1"):format(formatTime(game.time)), 0, H * 0.40, W, "center")
  end
end

local function drawBackground()
  if maze.bgShader and maze.bg then
    love.graphics.setShader(maze.bgShader)
    maze.bgShader:send("uResolution", { W, H })
    maze.bgShader:send("uTime", love.timer.getTime())
    maze.bgShader:send("uA", maze.bg.a)
    maze.bgShader:send("uB", maze.bg.b)
    maze.bgShader:send("uC", maze.bg.c)
    maze.bgShader:send("uSeed", maze.bg.seed)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.rectangle("fill", 0, 0, W, H)
    love.graphics.setShader()
    return
  end

  -- fallback: simple brighter flat background
  love.graphics.setColor(0.18, 0.2, 0.24, 1)
  love.graphics.rectangle("fill", 0, 0, W, H)
end

function love.load()
  love.window.setMode(W, H, { resizable = false, vsync = 1 })
  love.graphics.setBackgroundColor(0.16, 0.18, 0.22, 1)
  love.math.setRandomSeed(os.time())
  maze.patternShader = buildPatternShader()
  maze.bgShader = buildBackgroundShader()
  maze.wallCanvas = love.graphics.newCanvas(W, H)
  local ok, img = pcall(love.graphics.newImage, "assets/player_cut.png")
  if not (ok and img) then
    ok, img = pcall(love.graphics.newImage, "assets/player.png")
  end
  if ok and img then
    player.img = img
    player.iw, player.ih = img:getWidth(), img:getHeight()
    img:setFilter("linear", "linear")
  end
  startLevel(1)
end

function love.update(dt)
  if game.mode == "play" and game.status == "playing" then
    game.time = game.time + dt
  end
  updatePlayer(dt)
end

function love.draw()
  drawBackground()
  if game.mode == "levelSelect" then
    drawLevelSelect()
    return
  end

  drawMaze()
  drawPlayer()
  drawHUD()
end

function love.keypressed(key)
  if key == "escape" then
    if game.mode == "levelSelect" then
      game.mode = "play"
    else
      love.event.quit()
    end
    return
  end

  if key == "tab" then
    game.mode = (game.mode == "levelSelect") and "play" or "levelSelect"
    return
  end

  if game.mode == "levelSelect" then
    -- allow direct select via number keys while in menu (two-digit via Shift+10 still supported)
    if key:match("^[0-9]$") then
      local n = tonumber(key)
      if n == 0 then n = 10 end
      local add10 = love.keyboard.isDown("lshift", "rshift") and 10 or 0
      local target = clamp(n + add10, 1, game.maxLevel)
      startLevel(target)
      return
    end
    if key == "backspace" or key == "return" or key == "kpenter" then
      game.mode = "play"
      return
    end
    return
  end

  if (key == "return" or key == "kpenter") and game.status == "cleared" then
    startLevel(game.level + 1)
    return
  end

  if game.status == "finished" and key == "space" then
    startLevel(1)
    return
  end

  if key == "space" then
    startLevel(game.level)
    return
  end

  if key == "up" or key == "w" then attemptMove(1) end
  if key == "right" or key == "d" then attemptMove(2) end
  if key == "down" or key == "s" then attemptMove(3) end
  if key == "left" or key == "a" then attemptMove(4) end
end

function love.mousepressed(x, y, button)
  if button ~= 1 then return end
  if game.mode ~= "levelSelect" then return end

  local gridCols, gridRows = 10, 10
  local marginX, marginTop, marginBottom = 40, 60, 70
  local gap = 6
  local cellW = math.floor((W - marginX * 2 - gap * (gridCols - 1)) / gridCols)
  local cellH = math.floor((H - marginTop - marginBottom - gap * (gridRows - 1)) / gridRows)
  local size = math.min(cellW, cellH)
  local gridW = gridCols * size + gap * (gridCols - 1)
  local ox = math.floor((W - gridW) / 2)
  local oy = marginTop

  for i = 1, 100 do
    local idx = i - 1
    local gx = idx % gridCols
    local gy = math.floor(idx / gridCols)
    local rx = ox + gx * (size + gap)
    local ry = oy + gy * (size + gap)
    if x >= rx and x <= rx + size and y >= ry and y <= ry + size then
      startLevel(i)
      return
    end
  end
end

