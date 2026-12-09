--[[ ===========================================================================
  PalThrowSummon 0.8 - arremessa a esfera do Pal escolhido no time e o Pal
  aparece onde a esfera cai (mecanica removida no Palworld v0.3.11).

  Mecanismo (nao reimplementa fisica nem invocacao): o jogo ainda tem a arma de
  arremesso de Pal (LoadoutSelectorComponent.ThrowOtomoPalWeapon) e o projetil
  BP_ThrowPal_ThrowObject_C. O mod so:
    1. equipa essa arma no ShooterComponent (AttachWeapon) e mira (SetAiming);
    2. dispara pelo RPC ChangeIsShooting_ToServer com bRequestedThrowObject=true (o
       servidor descarta arremesso com =false: causa da falha da v0.4); se a esfera nao
       aparecer, tenta o caminho do clique (ShooterComponent.PullTrigger/ReleaseTrigger) e
       por fim =false (ate 4 tentativas no mesmo E; para na primeira que funcionar);
    3. devolve a arma que o jogador tinha (TryEquipNowSelectedWeapon).
  A queda e a invocacao no ponto de impacto sao do proprio jogo, no servidor.

  Comeca LIGADO (mode = "ativo" no config). A tecla toggle_key (padrao F3) desliga/religa
  em jogo; desligado = "seco": nenhuma funcao que muda estado e chamada, so registra o que
  faria. A troca so vale com o mod parado e nao e salva. Depois de auto_off_after E
  seguidos sem esfera o mod se desliga sozinho e o E volta ao normal do jogo.

  Seguranca (licoes do PWProjection e do PWReader):
    * a tecla so levanta uma bandeira; todo acesso ao engine e na game thread
      (ExecuteInGameThread) e dentro de pcall;
    * nada de engine no carregamento: espera start_delay, jogador valido por
      settle_seconds e nenhum LoadMap por loadmap_quiet_seconds;
    * LoadMapPre (gancho so de bandeira) aborta qualquer acao em curso;
    * nenhum UObject e guardado entre ticks: tudo e buscado de novo e conferido
      com IsValid logo antes do uso;
    * passo escrito no log ANTES de cada chamada (a ultima linha aponta o culpado);
    * passo do arremesso que falha ABORTA a sequencia com limpeza (solta o tiro se
      ja apertado, encerra a mira, devolve a arma) e o mod volta a ficar livre;
    * proibido: StaticFindObject, os.setlocale, os.execute, io.popen, escrita em
      arquivo, recolher o Pal por PalUtility (crash em cliente sem autoridade),
      ChallengeCapture/ActivateCurrentOtomo*/ActivatePalByHandle, hooks de aggro.
=========================================================================== ]]

local MOD = "PalThrowSummon"
local VERSION = "0.8.0"

local function api(name) return rawget(_G, name) end

local function script_dir()
    local src = debug.getinfo(1, "S").source or ""
    src = src:gsub("^@", "")
    return src:match("^(.*)[/\\][^/\\]*$") or "."
end

local CFG = {
    mode = "ativo",
    key = "E",             -- nome no enum Key do UE4SS (E = invocar Pal no jogo)
    key_ue = nil,          -- nome do FKey do Unreal para IsInputKeyDown (padrao = key)
    toggle_key = "F3",     -- desliga/religa em jogo
    hold_to_aim = true,    -- segura E = mira; solta = arremessa (toque rapido = arremesso reto)
    suppress_vanilla_summon = true, -- ligado e sem Pal fora: desliga a invocacao ao lado do jogo
    start_delay_seconds = 10,
    settle_seconds = 3,
    loadmap_quiet_seconds = 8,
    tick_ms = 50,
    check_ms = 1000,
    sync_ms = 500,
    cooldown_ms = 2000,
    fire_hold_ms = 150,
    restore_ms = 500,
    aim_timeout_ms = 8000,
    track_ms = 6000,
    ball_wait_ms = 2500,   -- sem Pal ate aqui depois de soltar = disparo falhou (vazio ou sem esfera)
    empty_retries = 0,     -- esfera saiu e nenhum Pal: NAO refaz (refazer gera segunda esfera)
    max_shots = 4,         -- teto de disparos num mesmo E (todas as tentativas somadas)
    giveback_ms = 5000,    -- E recusado pelo mod: o E volta ao jogo por esse tempo
    variants = "jogo,rpc_true", -- ordem das tentativas num mesmo E (max 4)
    auto_off_after = 2,    -- E seguidos sem esfera ate o mod se desligar sozinho (0 = nunca)
    max_log_lines = 400,
    max_log_bytes = 10000, -- teto do que o mod escreve no UE4SS.log por sessao
    use_loadmap_hook = true,
}
pcall(function()
    local user = dofile(script_dir() .. "\\config.lua")
    if type(user) == "table" then
        for k, v in pairs(user) do CFG[k] = v end
    end
end)
local ACTIVE = CFG.mode == "ativo"

-- ---------------------------------------------------------------- log

-- Teto fixo (max_log_bytes, 10 KB). Linhas normais param em 85% do teto; o resto fica
-- para falhas. Detalhe (passos, estado, sincronia do E) vai para um anel em memoria e so
-- e escrito quando um arremesso falha: arremesso que funciona custa ~2 linhas.
local log_lines, log_bytes = 0, 0
local RING_MAX = 24
local ring = {}
local function log(msg, kind)
    local line = string.format("[%s] %s\n", MOD, tostring(msg))
    local cap = CFG.max_log_bytes
    if kind ~= "f" then cap = math.floor(cap * 0.85) end
    if log_lines >= CFG.max_log_lines or log_bytes + #line > cap then return end
    log_lines = log_lines + 1
    log_bytes = log_bytes + #line
    pcall(function() print(line) end)
end
local function detail(msg)
    ring[#ring + 1] = tostring(msg)
    if #ring > RING_MAX then table.remove(ring, 1) end
end
local function flush_detail()
    for _, l in ipairs(ring) do log("  " .. l, "f") end
    ring = {}
end
local function drop_detail() ring = {} end

local function secs(ms) return string.format("%.0f s", math.ceil(math.max(ms, 0) / 1000)) end

local step_n = 0
local function step(what)
    step_n = step_n + 1
    detail(">> " .. step_n .. " " .. what)
end

-- ---------------------------------------------------------------- estado (so memoria)

local S = {
    now = 0,              -- ms desde o carregamento (somado a cada tick do LoopAsync)
    phase = "boot",       -- boot | wait | ready | aiming | firing | tracking | cooldown
    busy = false,         -- ha um job na game thread
    key_flag = false,     -- tecla apertada (setada pelo callback da tecla)
    player_since = nil,   -- desde quando o jogador e valido
    world_addr = nil,
    last_loadmap = nil,
    last_check = -1e9,
    phase_at = 0,
    shot_id = 0,
    seen_ball = false,
    balls = {},           -- enderecos das esferas NOVAS vistas no E em curso (so memoria)
    old_balls = {},       -- esferas que ja existiam antes do E (ficam no mundo; nao contam)
    restored = true,      -- a arma ja foi devolvida neste E
    restore_how = nil,    -- "fim da animacao" | "Pal fora" | outro
    saw_montage = false,  -- alguma montagem tocou no personagem depois do disparo
    ball_at = nil,        -- quando a primeira esfera nova apareceu
    montage_at_ball = nil,-- nome da montagem tocando quando a esfera apareceu
    ball_count = 0,
    released = false,
    toggle_flag = false,
    suppressed = nil,     -- estado aplicado do SetDisableThrowPalFlag (nil = desconhecido)
    suppress_pc = nil,    -- endereco do controlador onde foi aplicado
    last_sync = -1e9,
    last_ball = nil,
    variant = 1,          -- tentativa atual no E em curso
    fail_streak = 0,      -- E seguidos sem Pal
    throw_n = 0,          -- numero do E aceito (para casar as linhas do log)
    giveback_until = 0,   -- ate quando o E fica com o jogo depois de uma recusa
    shots = 0,            -- disparos feitos no E em curso
    empties = 0,          -- disparos vazios (esfera sem Pal) no E em curso
    dry = not ACTIVE,
}

local function set_phase(p)
    S.phase = p
    S.phase_at = S.now
end

-- ---------------------------------------------------------------- engine (so na game thread)

local function valid(o)
    if o == nil then return false end
    local ok, r = pcall(function() return o:IsValid() end)
    return ok and r == true
end

local function addr(o)
    local ok, a = pcall(function() return o:GetAddress() end)
    return ok and a or nil
end

-- Controlador LOCAL (num host de mundo ha varios PalPlayerController).
local function local_pc()
    local find = api("FindAllOf")
    if not find then return nil end
    local ok, list = pcall(find, "PalPlayerController")
    if not ok or type(list) ~= "table" then return nil end
    for _, pc in ipairs(list) do
        if valid(pc) then
            local okL, isLocal = pcall(function() return pc:IsLocalController() end)
            if okL and isLocal == true then return pc end
        end
    end
    return nil
end

-- Contexto buscado do zero a cada uso; nada disto sobrevive ao tick.
local function context()
    local pc = local_pc()
    if not pc then return nil, "sem controlador local" end
    local okC, char = pcall(function() return pc.Pawn end)
    if not okC or not valid(char) then return nil, "sem personagem" end
    local okS, shooter = pcall(function() return char.ShooterComponent end)
    if not okS or not valid(shooter) then return nil, "sem ShooterComponent" end
    local okL, selector = pcall(function() return char.LoadoutSelectorComponent end)
    if not okL or not valid(selector) then return nil, "sem LoadoutSelectorComponent" end
    local holder = nil
    local find = api("FindAllOf")
    local okH, holders = pcall(find, "PalOtomoHolderComponentBase")
    local pca = addr(pc)
    if okH and type(holders) == "table" then
        for _, h in ipairs(holders) do
            if valid(h) then
                local okO, owner = pcall(function() return h:GetOwner() end)
                if okO and valid(owner) and addr(owner) == pca then holder = h break end
            end
        end
    end
    if not holder then return nil, "sem OtomoHolder do jogador" end
    return { pc = pc, char = char, shooter = shooter, selector = selector, holder = holder }
end

local function world_addr(pc)
    local ok, w = pcall(function() return pc:GetWorld() end)
    if ok and valid(w) then return addr(w) end
    return nil
end

-- Condicoes para mirar. Devolve (ok, motivo, ball).
local function can_throw(ctx)
    local okA, active = pcall(function() return ctx.holder:TryGetSpawnedOtomo() end)
    if okA and valid(active) then return false, "ja ha um Pal fora (o E do proprio jogo recolhe; o mod nao recolhe)" end
    local okD, dead = pcall(function() return ctx.holder:IsDeadSelectedOtomo() end)
    if okD and dead == true then return false, "Pal selecionado esta desmaiado" end
    local okB, ball = pcall(function() return ctx.selector.ThrowOtomoPalWeapon end)
    if not okB or not valid(ball) then return false, "sem ThrowOtomoPalWeapon (time vazio?)" end
    local okAim, canAim = pcall(function() return ctx.shooter:CanAim() end)
    if okAim and canAim == false then return false, "o jogo nao permite mirar agora" end
    return true, "ok", ball
end

local function has_authority(ctx)
    local ok, r = pcall(function() return ctx.char:HasAuthority() end)
    return ok and r == true
end

-- Assinaturas reais (lidas da reflexao do Palworld-Win64-Shipping.exe de 2026-12-09).
local SIG = {
    ["Shooter:AttachWeapon"] = "weapon, bSkipLocalControlCheck",
    ["Shooter:SetAiming"] = "Priority, bIsAiming",
    ["Shooter:EndAim"] = "bAllEndAim",
    ["Shooter:ChangeIsShooting_ToServer"] = "id, isShooting, bCanShootOnRelease, bRequestedThrowObject",
    ["Shooter:PullTrigger"] = "",
    ["Shooter:ReleaseTrigger"] = "",
    ["LoadoutSelector:AttachSpawnOtomoPalThrowWeapon_ToServer"] = "IssuerID, IsAttach, ShouldEquipDummyWeapon",
    ["LoadoutSelector:TryEquipNowSelectedWeapon"] = "",
}

-- Devolve (ok, erro). No seco so registra o que faria e a assinatura esperada.
local function call(desc, fn)
    if S.dry then
        local name = desc:match("^([^%(]+)")
        local sig = SIG[name]
        log("[seco] faria: " .. desc .. (sig and ("  [assinatura " .. name .. "(" .. sig .. ")]") or ""))
        return true
    end
    step(desc)
    local ok, err = pcall(fn)
    if not ok then log("falhou: " .. desc .. ": " .. tostring(err), "f") end
    return ok, err
end

local function presentation(ctx, on)
    if has_authority(ctx) then return end
    call("LoadoutSelector:AttachSpawnOtomoPalThrowWeapon_ToServer(0," .. tostring(on) .. ",false)", function()
        ctx.selector:AttachSpawnOtomoPalThrowWeapon_ToServer(0, on, false)
    end)
end

local function restore(ctx)
    if S.restored then return end
    S.restored = true
    presentation(ctx, false)
    call("LoadoutSelector:TryEquipNowSelectedWeapon()", function() ctx.selector:TryEquipNowSelectedWeapon() end)
end

-- ---------------------------------------------------------------- formas de disparar
-- Lido do exe de 2026-12-09 (sem chamar o jogo):
--  * ShooterComponent.PullTrigger/ReleaseTrigger e o que o clique do jogador chama. O
--    PullTrigger nativo calcula bRequestedThrowObject = (arma atual e do tipo ThrowObject)
--    e manda o RPC com o id certo pelo controlador.
--  * ChangeIsShooting_ToServer_Implementation (0x142c9f530) so repassa ao ChangeIsShooting_ToALL;
--    o _ToALL (0x142c9f3e0) IGNORA em silencio isShooting=true com arma do tipo ThrowObject
--    (WeaponType 1) e bRequestedThrowObject=false, no servidor e nos clientes: foi o que
--    aconteceu na v0.4 (todas as chamadas aceitas, nenhuma esfera).
--  * O id do RPC NAO e um contador: o PullTrigger nativo usa 0x1432e8cd0 =
--    GetPlayerController(0).PlayerState.PlayerId, e o _ToALL (0x142c9f406: cmp eax,ebx; je)
--    pula o disparo no cliente cujo PlayerId e esse id. Com contador (v0.4-v0.6) o cliente do
--    dono recebia o proprio disparo de volta e arremessava DE NOVO localmente: duas animacoes
--    e duas esferas por E (teste da v0.6, 05:51). O mod publico antigo tinha o mesmo erro.
--  * "jogo" (PullTrigger/ReleaseTrigger) e o caminho de todo arremesso de esfera de captura do
--    jogo hoje: arremesso local uma vez + RPC com o PlayerId e a bandeira certos.
--  * rpc_true (reserva) usa o PlayerId real; sem PlayerId legivel, nao dispara.
-- Tentativas em ordem num mesmo E; para na primeira que fizer a esfera aparecer.
-- PlayerId do controlador local (o mesmo que o jogo poe no disparo). So leitura.
local function player_id(ctx)
    local ok, v = pcall(function() return ctx.pc.PlayerState.PlayerId end)
    if ok and type(v) == "number" then return math.floor(v) end
    return nil
end

local VARIANT = {
    jogo = {
        label = "jogo (PullTrigger/ReleaseTrigger, o caminho do clique)",
        fire = function(ctx, id, on)
            if on then
                return call("Shooter:PullTrigger()", function() ctx.shooter:PullTrigger() end)
            end
            return call("Shooter:ReleaseTrigger()", function() ctx.shooter:ReleaseTrigger() end)
        end,
    },
    rpc_true = {
        label = "RPC ChangeIsShooting_ToServer com bRequestedThrowObject=true",
        flag = true,
    },
    rpc_false = {
        label = "RPC ChangeIsShooting_ToServer com bRequestedThrowObject=false (v0.4)",
        flag = false,
    },
}
for _, v in pairs(VARIANT) do
    if v.fire == nil then
        local flag = v.flag
        v.fire = function(ctx, _, on)
            local id = player_id(ctx)
            if id == nil then
                if S.dry then id = "PlayerId" else
                    log("falhou: sem PlayerId legivel; RPC nao enviado (evita o arremesso duplo)", "f")
                    return false, "sem PlayerId"
                end
            end
            return call("Shooter:ChangeIsShooting_ToServer(" .. id .. "," .. tostring(on) .. ",false," .. tostring(flag) .. ")", function()
                ctx.shooter:ChangeIsShooting_ToServer(id, on, false, flag)
            end)
        end
    end
end

local function variant_list()
    local out = {}
    local src = CFG.variants
    if type(src) == "string" then
        for name in src:gmatch("[%w_]+") do
            if VARIANT[name] and #out < 4 then out[#out + 1] = name end
        end
    end
    if #out == 0 then out = { "jogo", "rpc_true" } end
    return out
end

local function cur_variant()
    local list = variant_list()
    return list[S.variant], list
end

-- ---------------------------------------------------------------- diagnostico (so leitura)

local function read(fn)
    local ok, v = pcall(fn)
    if not ok then return "erro" end
    if v == nil then return "nil" end
    if type(v) == "boolean" or type(v) == "number" then return tostring(v) end
    if type(v) == "string" then return v end
    if valid(v) then
        local okN, n = pcall(function() return v:GetFName():ToString() end)
        return okN and tostring(n) or "objeto"
    end
    return "invalido"
end

local function current_weapon(ctx)
    local ok, w = pcall(function() return ctx.shooter:GetHasWeapon() end)
    if ok and valid(w) then return w end
    return nil
end

-- Uma linha com o estado real da arma, do Shooter e do seletor (nada que mude estado).
local function snapshot(ctx, ball, tag)
    if not ctx then return "estado[" .. tag .. "]: sem contexto" end
    local w = current_weapon(ctx)
    local same = (w and ball and addr(w) == addr(ball)) and "sim" or "nao"
    return (string.format(
        "estado[%s]: autoridade=%s atirando=%s mirando=%s podeAtirar=%s podeMirar=%s recarregando=%s arma=%s tipoArma=%s armaEhEsfera=%s esfera=%s tipo=%s cooldown=%s vazia=%s balas=%s palFora=%s selValido=%s",
        tag, read(function() return ctx.char:HasAuthority() end),
        read(function() return ctx.shooter:IsShooting() end),
        read(function() return ctx.shooter:IsAiming() end),
        read(function() return ctx.shooter:CanShoot() end),
        read(function() return ctx.shooter:CanAim() end),
        read(function() return ctx.shooter:IsReloading() end),
        w and read(function() return w end) or "nenhuma",
        w and read(function() return w.WeaponType end) or "?", same,
        ball and read(function() return ball end) or "nenhuma",
        ball and read(function() return ball.WeaponType end) or "?",
        ball and read(function() return ball:IsCoolDown() end) or "?",
        ball and read(function() return ball:IsEmptyMagazine() end) or "?",
        ball and read(function() return ball:GetRemainBulletCount() end) or "?",
        read(function() return valid(ctx.holder:TryGetSpawnedOtomo()) end),
        read(function() return ctx.holder:IsValidCurrentSelectPalActor() end)))
end

-- Pal selecionado no time: especie (nome do ator), slot e o que o jogo acha dele (so leitura).
local function pal_info(ctx)
    if not ctx then return "Pal ?" end
    local h = ctx.holder
    -- so os estados verdadeiros (ou ilegiveis, com "?") entram na lista, para caber no log
    local flags = {}
    local function flag(name, fn)
        local v = read(fn)
        if v == "true" then flags[#flags + 1] = name
        elseif v ~= "false" then flags[#flags + 1] = name .. "?" end
    end
    flag("fora", function() return valid(h:TryGetSpawnedOtomo()) end)
    flag("ativo", function() return h:IsActivatedSelectOtomo() end)
    flag("morto", function() return h:IsDeadSelectedOtomo() end)
    flag("montado", function() return h:IsRidingBySelectSlotID() end)
    return string.format("Pal=%s slot=%s [%s]",
        read(function() return h:TryGetCurrentSelectPalActor() end),
        read(function() return h:GetSelectedOtomoID() end),
        table.concat(flags, ","))
end

-- ---------------------------------------------------------------- limpeza

-- Passo do arremesso falhou: limpa o que ja foi feito e libera o mod NA HORA
-- (nada de "esfera no ar"). Cada limpeza e independente; falha de uma nao para as outras.
local function abort(ctx, what, err, done)
    log("falhou: arremesso abortado no passo " .. what .. " (" .. tostring(err) .. "); limpando", "f")
    if ctx then
        if done.pressed then
            local name = cur_variant()
            if name then VARIANT[name].fire(ctx, S.shot_id, false) end
        end
        if done.aimed then call("Shooter:EndAim(true)", function() ctx.shooter:EndAim(true) end) end
        restore(ctx)
    end
    S.released, S.seen_ball, S.last_ball = false, false, nil
    S.key_flag = false
    set_phase("ready")
    flush_detail()
    log("livre de novo: " .. CFG.key .. " ja pode ser usado", "f")
end

-- ---------------------------------------------------------------- jobs da game thread

local function job_check()
    local pc = local_pc()
    local ctx = pc and context() or nil
    if not ctx then
        S.player_since = nil
        return
    end
    local w = world_addr(pc)
    if w ~= S.world_addr then
        S.world_addr = w
        S.player_since = S.now
        return
    end
    S.player_since = S.player_since or S.now
end

local function mode_name() return S.dry and "DESLIGADO (so registra)" or "LIGADO (arremessa)" end

-- Montagem tocando no personagem (o arremesso e uma AnimMontage). So leitura.
-- Devolve o nome, "" se nenhuma, nil se nao deu para ler.
local function active_montage(ctx)
    local ok, name = pcall(function()
        local ai = ctx.char.Mesh:GetAnimInstance()
        if not valid(ai) then return nil end
        local mt = ai:GetCurrentActiveMontage()
        if not valid(mt) then return "" end
        return mt:GetFName():ToString()
    end)
    if ok and type(name) == "string" then return name end
    return nil
end

-- Esferas que ja estao no mundo antes do E (as de arremessos anteriores ficam la).
local function mark_old_balls()
    S.old_balls = {}
    local ok, balls = pcall(api("FindAllOf"), "BP_ThrowPal_ThrowObject_C")
    if ok and type(balls) == "table" then
        for _, b in ipairs(balls) do
            local a = valid(b) and addr(b)
            if a then S.old_balls[a] = true end
        end
    end
end

local function job_begin()
    local ctx, why = context()
    if not ctx then log(CFG.key .. " ignorado; MODO " .. mode_name() .. "; nao mira: " .. why) set_phase("ready") return end
    local ok, reason, ball = can_throw(ctx)
    if not ok then
        log(CFG.key .. " ignorado; " .. reason .. "; " .. pal_info(ctx))
        -- O mod recusou e o E do jogo estava desligado por ele: este E nao fez nada. Devolve o
        -- E ao jogo por giveback_ms para o proximo E fazer a invocacao normal (nunca fica preso).
        if not S.dry and S.suppressed and not reason:find("Pal fora", 1, true) then
            S.giveback_until = S.now + CFG.giveback_ms
            S.last_sync = -1e9
            log("E devolvido ao jogo por " .. secs(CFG.giveback_ms) .. ": o proximo E faz a invocacao normal")
        end
        set_phase("ready")
        return
    end
    drop_detail()
    S.throw_n = S.throw_n + 1
    log(CFG.key .. " aceito #" .. S.throw_n .. (S.dry and ("; MODO " .. mode_name()) or "") .. "; " .. pal_info(ctx))
    if not S.dry then detail(snapshot(ctx, ball, "antes")) end
    mark_old_balls()
    S.restored, S.restore_how = false, nil
    S.saw_montage, S.ball_at, S.montage_at_ball = false, nil, nil
    local ok, err = call("Shooter:AttachWeapon(ThrowOtomoPalWeapon,false)", function() ctx.shooter:AttachWeapon(ball, false) end)
    if not ok then return abort(ctx, "AttachWeapon", err, {}) end
    presentation(ctx, true)
    ok, err = call("Shooter:SetAiming(1,true)", function() ctx.shooter:SetAiming(1, true) end)
    if not ok then return abort(ctx, "SetAiming", err, { aimed = true }) end
    set_phase("aiming")
end

local function key_down(ctx)
    local fname = api("FName")
    local ok, down = pcall(function()
        local k = CFG.key_ue or CFG.key
        return ctx.pc:IsInputKeyDown({ KeyName = fname and fname(k) or k })
    end)
    return ok and down == true
end

-- So leitura: esfera NOVA no mundo (posicao) e Pal do jogador fora.
local function look(ctx)
    local find = api("FindAllOf")
    local ok, balls = pcall(find, "BP_ThrowPal_ThrowObject_C")
    local any = false
    if ok and type(balls) == "table" then
        for _, b in ipairs(balls) do
            local ba = valid(b) and addr(b)
            if ba and not S.old_balls[ba] then
                local okP, p = pcall(function() return b:K2_GetActorLocation() end)
                if okP and p then
                    any = true
                    S.seen_ball = true
                    if not S.balls[ba] then
                        S.balls[ba] = true
                        S.ball_count = S.ball_count + 1
                    end
                    local okX, x, y, z = pcall(function() return p.X, p.Y, p.Z end)
                    if okX and type(x) == "number" and (x ~= 0 or y ~= 0 or z ~= 0) then
                        S.last_ball = { x = x, y = y, z = z }
                    end
                end
            end
        end
    end
    local pal = nil
    if ctx then
        local okA, a = pcall(function() return ctx.holder:TryGetSpawnedOtomo() end)
        if okA and valid(a) then pal = a end
    end
    return any, pal
end

-- Aperta o gatilho na tentativa atual (so se a arma na mao for mesmo a esfera do Pal).
local press_variant, all_failed
function press_variant(ctx)
    local name = cur_variant()
    if not S.dry and S.shots >= CFG.max_shots then return all_failed(ctx) end
    S.shot_id = S.shot_id + 1
    S.shots = S.shots + 1
    S.released = false
    S.seen_ball = false
    if not S.dry then
        local _, pal = look(ctx)
        if pal then
            drop_detail()
            log("funcionou #" .. S.throw_n .. ": Pal fora antes do disparo " .. (S.shots + 1) .. "; nao dispara de novo")
            S.fail_streak = 0
            restore(ctx)
            set_phase("tracking")
            return
        end
        local ok, why, ball = can_throw(ctx)
        if not ok then
            return abort(ctx, "conferir condicoes", why .. "; nao dispara", {})
        end
        local w = current_weapon(ctx)
        if not w or addr(w) ~= addr(ball) then
            return abort(ctx, "conferir arma", "a arma na mao nao e a esfera do Pal; nao dispara", {})
        end
    end
    if S.dry then
        -- seco: mostra todas as tentativas, sem chamar nada
        for i, n in ipairs(select(2, cur_variant())) do
            log("tentativa " .. i .. ": " .. VARIANT[n].label)
            VARIANT[n].fire(ctx, S.shot_id, true)
            VARIANT[n].fire(ctx, S.shot_id, false)
        end
        S.released = true
        set_phase("firing")
        return
    end
    detail("tentativa " .. S.variant .. ": " .. VARIANT[name].label)
    local ok, err = VARIANT[name].fire(ctx, S.shot_id, true)
    if not ok then
        -- o tiro pode ter chegado ao servidor antes do erro: solta por garantia
        VARIANT[name].fire(ctx, S.shot_id, false)
        local _, list = cur_variant()
        if S.variant < #list then
            log("tentativa " .. S.variant .. " (" .. name .. ") deu erro; passando para a proxima", "f")
            S.variant = S.variant + 1
            return press_variant(ctx)
        end
        return abort(ctx, name .. " (apertar)", err, {})
    end
    set_phase("firing")
end

local function job_aiming()
    local ctx, why = context()
    if not ctx then log("mira abortada: " .. why) set_phase("cooldown") return end
    local release
    if CFG.hold_to_aim then
        release = not key_down(ctx)   -- ler o estado da tecla nao envia nada
    else
        release = S.key_flag
        S.key_flag = false
    end
    if S.now - S.phase_at > CFG.aim_timeout_ms then
        log("mira cancelada por tempo")
        call("Shooter:EndAim(true)", function() ctx.shooter:EndAim(true) end)
        restore(ctx)
        set_phase("cooldown")
        return
    end
    if not release then return end
    local ok, err = call("Shooter:EndAim(true)", function() ctx.shooter:EndAim(true) end)
    if not ok then return abort(ctx, "EndAim", err, {}) end
    S.variant = 1
    S.shots, S.empties = 0, 0
    S.balls, S.ball_count = {}, 0
    S.seen_ball, S.last_ball = false, nil
    press_variant(ctx)
end

function all_failed(ctx)
    local okB, ball = pcall(function() return ctx.selector.ThrowOtomoPalWeapon end)
    detail(snapshot(ctx, okB and valid(ball) and ball or nil, "falhou"))
    S.fail_streak = S.fail_streak + 1
    log("falhou #" .. S.throw_n .. ": nenhum Pal depois de " .. S.shots .. " disparo(s); arma devolvida, livre de novo", "f")
    flush_detail()
    restore(ctx)
    drop_detail()
    if CFG.auto_off_after > 0 and S.fail_streak >= CFG.auto_off_after and not S.dry then
        S.dry = true
        S.last_sync = -1e9
        log("desligado sozinho depois de " .. S.fail_streak .. " E sem Pal: E volta ao normal do jogo (" .. CFG.toggle_key .. " religa)", "f")
    end
    set_phase("ready")
end

local function job_firing()
    local ctx, why = context()
    if not ctx then log("disparo abortado: " .. why) set_phase("cooldown") return end
    local name, list = cur_variant()
    local t = S.now - S.phase_at
    if t >= CFG.fire_hold_ms and not S.released then
        S.released = true
        local ok, err = VARIANT[name].fire(ctx, S.shot_id, false)
        if not ok then return abort(ctx, name .. " (soltar)", err, {}) end
        local w = current_weapon(ctx)
        detail("apos " .. name .. ": atirando=" .. read(function() return ctx.shooter:IsShooting() end)
            .. " arma=" .. (w and read(function() return w end) or "nenhuma")
            .. " tipo=" .. (w and read(function() return w.WeaponType end) or "?"))
    end
    if S.dry then
        if t >= CFG.restore_ms then
            restore(ctx)
            set_phase("cooldown")
        end
        return
    end
    -- So o Pal fora conta como sucesso (a esfera pode existir sem Pal: v0.5, 05:35:30).
    -- A arma volta NO FIM DA ANIMACAO de arremesso, com a esfera nova ja no ar: o servidor
    -- comecou a mesma montagem antes (recebeu o disparo antes de a nossa acabar), entao o
    -- ponto de soltura dele ja passou e a devolucao nao corre contra ele (o erro da v0.5 era
    -- devolver 1 ms depois do disparo). Sem montagem legivel, espera o Pal (como a v0.7).
    local any, pal = look(ctx)
    if S.released and not S.restored then
        local cur = active_montage(ctx)
        if cur and cur ~= "" then S.saw_montage = true end
        if any and not S.ball_at then
            S.ball_at = S.now
            S.montage_at_ball = cur
        end
        if S.ball_at and S.saw_montage and cur ~= nil
            and (S.montage_at_ball == "" or cur ~= S.montage_at_ball) then
            S.restore_how = "fim da animacao +" .. (S.now - S.phase_at) .. " ms (" .. tostring(S.montage_at_ball) .. ")"
            restore(ctx)
        end
    end
    if pal then
        if not S.released then
            -- o Pal saiu antes do "soltar": solta assim mesmo (nunca deixa o tiro preso)
            S.released = true
            VARIANT[name].fire(ctx, S.shot_id, false)
        end
        drop_detail()
        if not S.restored then S.restore_how = "Pal fora" end
        restore(ctx)
        log("funcionou #" .. S.throw_n .. ": tentativa " .. S.variant .. " (" .. name .. "), disparo " .. S.shots .. "; arma: " .. tostring(S.restore_how))
        S.fail_streak = 0
        S.released = false
        set_phase("tracking")
        return
    end
    if S.released and t >= CFG.fire_hold_ms + CFG.ball_wait_ms then
        if S.seen_ball then
            S.empties = S.empties + 1
            log("falhou #" .. S.throw_n .. ": arremesso vazio (esfera saiu, nenhum Pal em " .. secs(CFG.ball_wait_ms) .. ") na tentativa " .. S.variant .. " (" .. name .. "); esferas=" .. S.ball_count .. "; " .. pal_info(ctx), "f")
            if S.empties <= CFG.empty_retries and S.shots < CFG.max_shots then
                log("refazendo o disparo " .. name .. " uma vez", "f")
                return press_variant(ctx)
            end
            -- uma esfera ja saiu: outra tentativa geraria a segunda esfera; desiste aqui
            return all_failed(ctx)
        else
            log("falhou #" .. S.throw_n .. ": tentativa " .. S.variant .. " (" .. name .. ") sem esfera e sem Pal em " .. secs(CFG.ball_wait_ms) .. "; " .. pal_info(ctx), "f")
        end
        if S.variant < #list and S.shots < CFG.max_shots then
            S.variant = S.variant + 1
            return press_variant(ctx)
        end
        return all_failed(ctx)
    end
end

local function job_tracking()
    local ctx = context()
    local any, pal = look(ctx)
    if pal or not any or S.now - S.phase_at > CFG.track_ms then
        if ctx then restore(ctx) end
        local where = S.last_ball and string.format("(%.0f, %.0f, %.0f)", S.last_ball.x, S.last_ball.y, S.last_ball.z) or "?"
        local pal_at = "?"
        if pal then
            local okP, p = pcall(function() return pal:K2_GetActorLocation() end)
            if okP and p then pal_at = string.format("(%.0f, %.0f, %.0f)", p.X, p.Y, p.Z) end
        end
        log("resultado #" .. S.throw_n .. ": Pal em " .. pal_at .. ", esfera em " .. where .. ", esferas=" .. S.ball_count
            .. (S.ball_count >= 2 and " (ALERTA: mais de uma esfera neste E)" or ""))
        set_phase("cooldown")
    end
end

-- Invocacao "ao lado" do jogo (acao ThrowPal, tecla E): mod LIGADO e sem Pal fora,
-- desliga-a por uma bandeira propria do jogo para o E virar arremesso; com Pal fora, ou
-- com o mod DESLIGADO, devolve o E ao jogo (recolher/invocar normal).
local function job_sync()
    local ctx = context()
    if not ctx then return end
    local want = false
    if CFG.suppress_vanilla_summon and not S.dry and S.now >= S.giveback_until then
        local okA, active = pcall(function() return ctx.holder:TryGetSpawnedOtomo() end)
        want = not (okA and valid(active))
    end
    local pca = addr(ctx.pc)
    if S.suppressed == want and S.suppress_pc == pca then return end
    if S.suppressed == nil and want == false then
        S.suppressed, S.suppress_pc = false, pca
        return
    end
    step("PlayerController:SetDisableThrowPalFlag(" .. MOD .. "," .. tostring(want) .. ")")
    local fname = api("FName")
    local ok, err = pcall(function() ctx.pc:SetDisableThrowPalFlag(fname and fname(MOD) or MOD, want) end)
    if ok then
        S.suppressed, S.suppress_pc = want, pca
        detail(want and "E do jogo (invocar ao lado) desligado: E arremessa a esfera"
                    or "E do jogo devolvido (Pal fora ou mod desligado)")
    else
        log("falhou: SetDisableThrowPalFlag: " .. tostring(err))
        S.suppressed, S.suppress_pc = false, pca
    end
end

-- ---------------------------------------------------------------- laco (thread do LoopAsync)

local function run_job(fn)
    if S.busy then return end
    local exec = api("ExecuteInGameThread")
    if not exec then return end
    S.busy = true
    exec(function()
        local ok, err = pcall(fn)
        if not ok then
            log("erro no job: " .. tostring(err))
            if S.phase == "aiming" or S.phase == "firing" then
                pcall(function() abort(context(), S.phase, err, { aimed = true, pressed = S.phase == "firing" }) end)
            end
            set_phase("cooldown")
        end
        S.busy = false
    end)
end

local function loading()
    return S.last_loadmap ~= nil and S.now - S.last_loadmap < CFG.loadmap_quiet_seconds * 1000
end

local IDLE = { boot = true, wait = true, ready = true, cooldown = true }

local function apply_toggle()
    if not S.toggle_flag or not IDLE[S.phase] then return end
    S.toggle_flag = false
    S.dry = not S.dry
    S.last_sync = -1e9
    log("MODO " .. mode_name() .. " (tecla " .. CFG.toggle_key .. " alterna)")
end

-- Toda tecla de arremesso deixa uma linha no log, mesmo quando nao faz nada.
local function ignore_key(why)
    if not S.key_flag then return end
    S.key_flag = false
    log(CFG.key .. " ignorado; MODO " .. mode_name() .. "; " .. why)
end


local function tick()
    S.now = S.now + CFG.tick_ms
    apply_toggle()
    if S.now < CFG.start_delay_seconds * 1000 then
        ignore_key("mod iniciando (pronto em ~" .. secs(CFG.start_delay_seconds * 1000 - S.now + CFG.settle_seconds * 1000) .. " depois de entrar no mundo)")
        return false
    end
    if loading() then
        if S.phase ~= "wait" then
            log("mundo carregando: acao abortada, esperando assentar")
            S.player_since, S.world_addr = nil, nil
            S.suppressed, S.suppress_pc = nil, nil
            set_phase("wait")
        end
        ignore_key("mundo carregando (pronto ~" .. secs(S.last_loadmap + CFG.loadmap_quiet_seconds * 1000 - S.now + CFG.settle_seconds * 1000) .. " depois do ultimo carregamento)")
        return false
    end
    if S.phase == "boot" then set_phase("wait") end
    if S.phase == "wait" then
        if S.player_since and S.now - S.player_since >= CFG.settle_seconds * 1000 then
            log("pronto; MODO " .. mode_name() .. "; arremesso " .. CFG.key .. " (segure para mirar, solte para lancar), troca de modo " .. CFG.toggle_key)
            ignore_key("chegou junto com o pronto; aperte de novo")
            set_phase("ready")
        else
            if S.player_since then
                ignore_key("mundo assentando (pronto em ~" .. secs(S.player_since + CFG.settle_seconds * 1000 - S.now) .. ")")
            else
                ignore_key("esperando o jogador aparecer no mundo")
            end
            if S.now - S.last_check >= CFG.check_ms then
                S.last_check = S.now
                run_job(job_check)
            end
        end
        return false
    end
    if S.phase == "ready" then
        if S.key_flag then
            S.key_flag = false
            run_job(job_begin)
        elseif S.now - S.last_sync >= CFG.sync_ms then
            S.last_sync = S.now
            run_job(job_sync)
        end
    elseif S.phase == "aiming" then
        if CFG.hold_to_aim then ignore_key("ja mirando (solte para lancar)") end
        run_job(job_aiming)
    elseif S.phase == "firing" then
        ignore_key("arremesso em andamento")
        run_job(job_firing)
    elseif S.phase == "tracking" then
        ignore_key("esfera ainda no ar")
        run_job(job_tracking)
    elseif S.phase == "cooldown" then
        ignore_key("intervalo entre arremessos (" .. secs(CFG.cooldown_ms - (S.now - S.phase_at)) .. ")")
        if S.now - S.phase_at >= CFG.cooldown_ms then set_phase("ready") end
    end
    return false
end

-- ---------------------------------------------------------------- registro (sem engine)

local function on_key()
    -- Nada de engine aqui: o callback pode rodar fora da game thread. Sempre marca;
    -- o tick decide e SEMPRE registra o motivo no log.
    S.key_flag = true
end

local function on_toggle()
    -- So bandeira; a troca acontece no proximo tick com o mod parado.
    S.toggle_flag = true
end

local function on_loadmap()
    S.last_loadmap = S.now
end

local keys = api("Key")
local bind = api("RegisterKeyBind")
if keys and bind and keys[CFG.key] then
    bind(keys[CFG.key], on_key)
end
if keys and bind and CFG.toggle_key and CFG.toggle_key ~= CFG.key and keys[CFG.toggle_key] then
    bind(keys[CFG.toggle_key], on_toggle)
end
local pre = api("RegisterLoadMapPreHook")
if CFG.use_loadmap_hook and pre then
    pcall(pre, function() on_loadmap() end)
end
local loop = api("LoopAsync")
if loop then loop(CFG.tick_ms, tick) end

log("v" .. VERSION .. " carregado; MODO " .. mode_name() .. "; arremesso " .. CFG.key .. ", troca de modo " .. CFG.toggle_key)

-- Exposto so para os testes offline (no jogo a global nao existe e nada e devolvido).
if rawget(_G, "PTS_TEST") then
    return { S = S, CFG = CFG, tick = tick, on_key = on_key, on_toggle = on_toggle, on_loadmap = on_loadmap }
end
