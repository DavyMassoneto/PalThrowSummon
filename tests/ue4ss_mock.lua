-- UE4SS simulado para testar o main.lua do PalThrowSummon offline (Lua 5.4 via lupa).
-- Registra cada chamada; acusa acesso ao engine fora da game thread.

MOCK = {
    calls = {},          -- {"Obj:Metodo", args...}
    logs = {},
    gt_queue = {},
    in_gt = false,
    violations = {},
    loop_fn = nil,
    key_fn = nil,
    loadmap_fn = nil,
    find_calls = 0,
    -- cenario
    authority = true,
    key_down = false,
    active_pal = false,
    dead = false,
    has_ball = true,
    can_aim = true,
    attach_raises = false,
    fail = {},           -- {["Shooter:EndAim"]=true, ...}: a chamada levanta erro
    extra_remote_pc = false,
    ball_ticks = 3,      -- quantos jobs a esfera "voa" antes de cair
    ball_left = 0,
    -- eco do servidor (como o exe): o _ToALL volta a todos os clientes e so e pulado no
    -- cliente cujo PlayerId e o id do disparo. Eco aplicado = segundo arremesso local.
    player_id = 256,
    -- montagem do arremesso: toca por anim_ticks leituras depois do disparo aceito
    anim_ticks = 0,      -- 0 = sem montagem legivel nenhuma (cai no "Pal fora")
    anim_left = 0,
    anim_readable = true,
    anim_name = "AM_Throw_PalSphere",
    stale_balls = 0,     -- esferas de arremessos anteriores paradas no mundo
    echo_left = 0,       -- esfera extra do eco (segunda esfera)
    echoes = 0,          -- quantos ecos foram aplicados no cliente (segunda animacao)
    pal_spawned = false,
    ball_pos = nil,      -- posicao lida da esfera (nil = 990,1990,40)
    empty_shots = 0,     -- disparos aceitos em que a esfera voa e nenhum Pal sai
    -- servidor simulado (como o exe de 2026-12-09): disparo com arma ThrowObject e
    -- bRequestedThrowObject=false e ignorado; PullTrigger calcula a bandeira sozinho.
    accept = { jogo = true, rpc_true = true, rpc_false = false },
    cur_weapon = nil,    -- arma na mao do Shooter
    weapon_cooldown = false,
}

local function rec(name, ...)
    if not MOCK.in_gt then table.insert(MOCK.violations, name) end
    table.insert(MOCK.calls, { name, ... })
end

-- Como o UFunction do UE4SS: numero de parametros exato (assinatura do exe de 2026-12-09)
-- e falha sob demanda pelo cenario MOCK.fail.
local function ufn(name, want, ...)
    local got = select("#", ...)
    rec(name, ...)
    if got ~= want then
        error("UFunction expected " .. want .. " parameters, received " .. got)
    end
    if MOCK.fail[name] then error(name .. " falhou (cenario)") end
end

local function obj(name, fields)
    local o = fields or {}
    o.__name = name
    o.IsValid = function(self) return true end
    o.GetAddress = function(self) return tostring(self) end
    return o
end

local INVALID = { IsValid = function() return false end }

local world = obj("World")
local function fname_of(name)
    return { ToString = function(self) return name end }
end
local ball_weapon = obj("ThrowOtomoPalWeapon", {
    WeaponType = 1,
    IsCoolDown = function(self) return MOCK.weapon_cooldown end,
    IsEmptyMagazine = function(self) return false end,
    GetRemainBulletCount = function(self) return 1 end,
})
ball_weapon.GetFName = function(self) return fname_of("BP_ThrowPalWeapon_C_1") end
local gun = obj("Gun")
gun.GetFName = function(self) return fname_of("BP_Bow_C_1") end
MOCK.cur_weapon = gun

local function start_ball()
    if MOCK.cur_weapon == ball_weapon then
        MOCK.ball_left = MOCK.ball_ticks
        MOCK.anim_left = MOCK.anim_ticks
    end
end
local montage = { IsValid = function() return true end,
                  GetFName = function() return { ToString = function() return MOCK.anim_name end } end }
local anim_instance = obj("AnimInstance", {
    GetCurrentActiveMontage = function(self)
        if not MOCK.anim_readable then error("sem AnimInstance") end
        if MOCK.anim_left > 0 then
            MOCK.anim_left = MOCK.anim_left - 1
            return montage
        end
        return nil
    end,
})
local mesh = obj("Mesh", { GetAnimInstance = function(self) return anim_instance end })
local pal_actor = obj("OtomoPal", {
    K2_GetActorLocation = function(self) return { X = 1000, Y = 2000, Z = 50 } end,
})
pal_actor.GetFName = function(self) return fname_of("BP_HorseKing_C_7") end
MOCK.sel_pal = pal_actor

local shooter = obj("Shooter", {
    AttachWeapon = function(self, w, skip)
        ufn("Shooter:AttachWeapon", 2, w and w.__name, skip)
        if MOCK.attach_raises then error("AttachWeapon explodiu") end
        MOCK.cur_weapon = w
    end,
    SetAiming = function(self, ...) ufn("Shooter:SetAiming", 2, ...) end,
    EndAim = function(self, ...) ufn("Shooter:EndAim", 1, ...) end,
    CanAim = function(self) return MOCK.can_aim end,
    CanShoot = function(self) return true end,
    IsShooting = function(self) return false end,
    IsAiming = function(self) return false end,
    IsReloading = function(self) return false end,
    GetHasWeapon = function(self) return MOCK.cur_weapon end,
    PullTrigger = function(self, ...)
        ufn("Shooter:PullTrigger", 0, ...)
        if MOCK.accept.jogo then start_ball() end
    end,
    ReleaseTrigger = function(self, ...) ufn("Shooter:ReleaseTrigger", 0, ...) end,
    -- (id, isShooting, bCanShootOnRelease, bRequestedThrowObject)
    ChangeIsShooting_ToServer = function(self, ...)
        ufn("Shooter:ChangeIsShooting_ToServer", 4, ...)
        local _, on, _, req = ...
        local id = select(1, ...)
        if on and ((req and MOCK.accept.rpc_true) or (not req and MOCK.accept.rpc_false)) then
            if id ~= MOCK.player_id and MOCK.cur_weapon == ball_weapon then
                MOCK.echoes = MOCK.echoes + 1          -- o cliente arremessa de novo, localmente
                MOCK.echo_left = MOCK.ball_ticks + 2
            end
            start_ball()
        end
    end,
})

local selector = obj("Selector", {
    TryEquipNowSelectedWeapon = function(self, ...)
        ufn("Selector:TryEquipNowSelectedWeapon", 0, ...)
        MOCK.cur_weapon = gun
    end,
    AttachSpawnOtomoPalThrowWeapon_ToServer = function(self, ...)
        ufn("Selector:AttachSpawnOtomoPalThrowWeapon_ToServer", 3, ...)
    end,
})
setmetatable(selector, { __index = function(t, k)
    if k == "ThrowOtomoPalWeapon" then return MOCK.has_ball and ball_weapon or INVALID end
end })

local char = obj("Char", {
    Mesh = mesh,
    ShooterComponent = shooter,
    LoadoutSelectorComponent = selector,
    HasAuthority = function(self) return MOCK.authority end,
})

local pc = obj("PC", {
    Pawn = char,
    PlayerState = setmetatable({}, { __index = function(t, k)
        if k == "PlayerId" then return MOCK.player_id end
    end }),
    IsLocalController = function(self) return true end,
    GetWorld = function(self) return world end,
    IsInputKeyDown = function(self, key) return MOCK.key_down end,
    SetDisableThrowPalFlag = function(self, ...) ufn("PC:SetDisableThrowPalFlag", 2, ...) end,
})
local remote_pc = obj("RemotePC", {
    Pawn = obj("RemoteChar"),
    IsLocalController = function(self) return false end,
    GetWorld = function(self) return world end,
})

local function make_holder(owner)
    return obj("Holder", {
        GetOwner = function(self) return owner end,
        TryGetSpawnedOtomo = function(self)
            if MOCK.active_pal or MOCK.pal_spawned then return pal_actor end
            return INVALID
        end,
        IsDeadSelectedOtomo = function(self) return MOCK.dead end,
        IsValidCurrentSelectPalActor = function(self) return true end,
        TryGetCurrentSelectPalActor = function(self) return MOCK.sel_pal end,
        GetSelectedOtomoID = function(self) return 0 end,
        IsActivatedSelectOtomo = function(self) return MOCK.active_pal or MOCK.pal_spawned end,
        IsRidingBySelectSlotID = function(self) return false end,
    })
end
local holder = make_holder(pc)
local remote_holder = make_holder(remote_pc)

local ball_proj = obj("BallProjectile", {
    K2_GetActorLocation = function(self) return MOCK.ball_pos or { X = 990, Y = 1990, Z = 40 } end,
})
local ball_echo = obj("BallEcho", {
    K2_GetActorLocation = function(self) return { X = 900, Y = 1900, Z = 60 } end,
})
-- O proprio jogo arremessa (clique real do dono) enquanto a esfera esta na mao.
function MOCK_NATIVE_CLICK()
    if MOCK.cur_weapon == ball_weapon then MOCK.echo_left = MOCK.ball_ticks + 2 end
end

function FindAllOf(name)
    MOCK.find_calls = MOCK.find_calls + 1
    if not MOCK.in_gt then table.insert(MOCK.violations, "FindAllOf " .. name) end
    if name == "PalPlayerController" then
        if MOCK.extra_remote_pc then return { remote_pc, pc } end
        return { pc }
    elseif name == "PalOtomoHolderComponentBase" then
        if MOCK.extra_remote_pc then return { remote_holder, holder } end
        return { holder }
    elseif name == "BP_ThrowPal_ThrowObject_C" then
        local out = {}
        for i = 1, MOCK.stale_balls do
            out[#out + 1] = obj("StaleBall" .. i, {
                K2_GetActorLocation = function(self) return { X = 5, Y = 5, Z = 5 } end })
            out[#out].GetAddress = function(self) return "stale" .. i end
        end
        if MOCK.echo_left > 0 then
            MOCK.echo_left = MOCK.echo_left - 1
            out[#out + 1] = ball_echo
        end
        if MOCK.ball_left > 0 then
            MOCK.ball_left = MOCK.ball_left - 1
            if MOCK.ball_left == 0 then
                if MOCK.empty_shots > 0 then MOCK.empty_shots = MOCK.empty_shots - 1
                else MOCK.pal_spawned = true end
            end
            out[#out + 1] = ball_proj
        end
        if #out == 0 then return nil end
        return out
    end
    return nil
end

function ExecuteInGameThread(fn) table.insert(MOCK.gt_queue, fn) end
function LoopAsync(ms, fn) MOCK.loop_fn = fn end
MOCK.binds = {}
function RegisterKeyBind(key, fn) MOCK.binds[key] = fn end
function RegisterLoadMapPreHook(fn) MOCK.loadmap_fn = fn end
function FName(s) return s end
Key = { V = "V", F12 = "F12", F5 = "F5", F3 = "F3", G = "G", E = "E" }
function print(s) table.insert(MOCK.logs, s) end

function MOCK_PUMP()
    local q = MOCK.gt_queue
    MOCK.gt_queue = {}
    for _, fn in ipairs(q) do
        MOCK.in_gt = true
        fn()
        MOCK.in_gt = false
    end
end

function MOCK_STRICT()
    setmetatable(_G, {
        __index = function(_, k) error("global indefinida: " .. tostring(k), 2) end,
        __newindex = function(_, k) error("global nova criada pelo mod: " .. tostring(k), 2) end,
    })
end
