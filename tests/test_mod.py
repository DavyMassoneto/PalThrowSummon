import re
from pathlib import Path

import pytest

from harness import MUTATING, SCRIPTS, Mod

ATIVO = {"mode": "ativo"}
CIS = "Shooter:ChangeIsShooting_ToServer"
NONE_OK = {"jogo": False, "rpc_true": False, "rpc_false": False}


@pytest.fixture
def mods():
    made = []

    def make(*a, **kw):
        m = Mod(*a, **kw)
        made.append(m)
        return m

    yield make
    for m in made:
        m.close()


def throw(m, hold_ms=400):
    """Jogador segura a tecla, mira e solta."""
    m.set(key_down=True)
    m.press()
    m.run_ms(hold_ms)
    m.set(key_down=False)
    m.run_ms(1500)


def shots(m):
    return [c for c in m.calls() if c[0] == CIS]


# ------------------------------------------------------------ carregamento e prontidao

def test_load_touches_no_engine(mods):
    m = mods()
    assert m.m.find_calls == 0 and m.calls() == []
    assert "carregado" in m.log_text() and "MODO DESLIGADO" in m.log_text()


def test_no_engine_before_start_delay(mods):
    m = mods(cfg={"start_delay_seconds": 5})
    m.run_ms(4500)
    assert m.m.find_calls == 0


def test_becomes_ready_after_settle(mods):
    m = mods()
    m.until_ready()
    assert m.ms >= 3000  # start_delay 1 s + settle 2 s (testes); padrao real em test_default_timings
    assert "pronto" in m.log_text()


def test_key_before_ready_is_ignored(mods):
    m = mods(cfg=ATIVO)
    m.press()
    m.until_ready()
    m.run_ms(500)
    assert m.throws() == []
    assert "E ignorado; MODO LIGADO" in m.log_text() and "mod iniciando" in m.log_text()


def test_default_timings_are_short():
    text = (SCRIPTS / "config.lua").read_text(encoding="ascii")
    val = lambda k: int(re.search(k + r"\s*=\s*(\d+)", text).group(1))
    assert val("start_delay_seconds") <= 10 and val("settle_seconds") <= 5 and val("loadmap_quiet_seconds") <= 10


def test_default_config_is_active():
    """v0.5: o dono nao aperta F3; o mod ja comeca ligado."""
    text = (SCRIPTS / "config.lua").read_text(encoding="ascii")
    assert re.search(r'mode\s*=\s*"ativo"', text)


def test_real_config_starts_active_and_throws_without_toggle(mods):
    m = mods(cfg={"mode": "ativo"})
    assert m.api.S.dry is False and "MODO LIGADO" in m.log_text()
    m.until_ready()
    throw(m)
    assert CIS in m.throws() and "funcionou" in m.log_text()


def test_installed_style_config_loads_without_harness_defaults(tmp_path):
    """O config.lua real do projeto e lido pelo main.lua real (sem o 'seco' dos testes)."""
    import lupa.lua54 as lupa
    from harness import MOCK
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(MOCK.read_text(encoding="utf-8"))
    lua.globals().PTS_TEST = True
    d = tmp_path / "Scripts"
    d.mkdir()
    for f in ("main.lua", "config.lua"):
        (d / f).write_bytes((SCRIPTS / f).read_bytes())
    src = (d / "main.lua").read_text(encoding="utf-8")
    api = lua.eval("function(src, name) return assert(load(src, name)) end")(src, "@" + str(d / "main.lua"))()
    assert api.S.dry is False and api.CFG.variants == "jogo,rpc_true"


# ------------------------------------------------------------ modo seco

def test_dry_mode_never_mutates_but_logs_plan(mods):
    m = mods()
    m.until_ready()
    throw(m)
    assert m.mutating() == []
    log = m.log_text()
    for what in ("AttachWeapon", "SetAiming", "ChangeIsShooting_ToServer", "PullTrigger", "TryEquipNowSelectedWeapon"):
        assert "[seco] faria: " in log and what in log


def test_dry_mode_lists_every_variant_in_order(mods):
    m = mods()
    m.until_ready()
    throw(m)
    log = m.log_text()
    i1, i2, i3 = log.index("tentativa 1: RPC"), log.index("tentativa 2: jogo"), log.index("tentativa 3: RPC")
    assert i1 < i2 < i3 and "bRequestedThrowObject=true" in log[i1:i2]


def test_dry_mode_still_checks_conditions(mods):
    m = mods(active_pal=True)
    m.until_ready()
    throw(m)
    assert "ja ha um Pal fora" in m.log_text()
    assert "[seco] faria" not in m.log_text()


# ------------------------------------------------------------ modo ativo

def test_active_host_call_order(mods):
    m = mods(cfg=ATIVO, authority=True)
    m.until_ready()
    throw(m)
    assert m.throws() == [
        "Shooter:AttachWeapon", "Shooter:SetAiming", "Shooter:EndAim",
        CIS, CIS, "Selector:TryEquipNowSelectedWeapon",
    ]
    sh = shots(m)
    assert all(len(c) == 5 for c in sh), sh  # 4 parametros (exe 2026-12-09)
    assert [c[2:] for c in sh] == [(True, False, True), (False, False, True)]
    assert sh[0][1] == sh[1][1]
    assert "UFunction expected" not in m.log_text()


def test_first_variant_sends_requested_throw_object_true(mods):
    """Causa da v0.4: o _ToALL do jogo descarta isShooting=true com ThrowObject e bandeira false."""
    m = mods(cfg=ATIVO)
    m.until_ready()
    throw(m)
    assert shots(m)[0][4] is True
    assert ": tentativa 1 (rpc_true)" in m.log_text()


def test_active_remote_client_requests_replicated_presentation(mods):
    m = mods(cfg=ATIVO, authority=False)
    m.until_ready()
    throw(m)
    pres = [c for c in m.calls() if c[0] == "Selector:AttachSpawnOtomoPalThrowWeapon_ToServer"]
    assert [p[2] for p in pres] == [True, False]


def test_refuses_when_pal_already_out(mods):
    m = mods(cfg=ATIVO, active_pal=True)
    m.until_ready()
    throw(m)
    assert m.throws() == []
    assert "ja ha um Pal fora" in m.log_text()


def test_refuses_when_selected_pal_fainted(mods):
    m = mods(cfg=ATIVO, dead=True)
    m.until_ready()
    throw(m)
    assert m.throws() == [] and "desmaiado" in m.log_text()


def test_refuses_without_throw_weapon(mods):
    m = mods(cfg=ATIVO, has_ball=False)
    m.until_ready()
    throw(m)
    assert m.throws() == [] and "ThrowOtomoPalWeapon" in m.log_text()


def test_refuses_when_game_disallows_aim(mods):
    m = mods(cfg=ATIVO, can_aim=False)
    m.until_ready()
    throw(m)
    assert m.throws() == []


def test_tracks_landing_and_pal_position(mods):
    m = mods(cfg=ATIVO)
    m.until_ready()
    throw(m)
    m.run_ms(1000)
    assert "resultado #1: Pal em (1000, 2000, 50), esfera em (990, 1990, 40)" in m.log_text()


def test_cooldown_blocks_second_throw(mods):
    m = mods(cfg={**ATIVO, "cooldown_ms": 5000})
    m.until_ready()
    throw(m)
    m.run_ms(500)
    before = m.names().count("Shooter:AttachWeapon")
    m.set(pal_spawned=False, ball_left=0)
    m.press()
    m.run_ms(300)
    assert m.names().count("Shooter:AttachWeapon") == before


def test_aim_timeout_cancels_and_restores(mods):
    m = mods(cfg={**ATIVO, "aim_timeout_ms": 1000})
    m.until_ready()
    m.set(key_down=True)
    m.press()
    m.run_ms(2000)
    names = m.throws()
    assert CIS not in names and "Shooter:PullTrigger" not in names
    assert names[-2:] == ["Shooter:EndAim", "Selector:TryEquipNowSelectedWeapon"]
    assert "cancelada por tempo" in m.log_text()


def test_two_press_mode(mods):
    m = mods(cfg={**ATIVO, "hold_to_aim": False})
    m.until_ready()
    m.press()
    m.run_ms(500)
    assert m.phase == "aiming"
    assert CIS not in m.names()
    m.press()
    m.run_ms(1000)
    assert m.names().count(CIS) == 2


def test_loadmap_while_aiming_aborts_everything(mods):
    m = mods(cfg=ATIVO)
    m.until_ready()
    m.set(key_down=True)
    m.press()
    m.run_ms(300)
    n = len(m.calls())
    m.loadmap()
    m.set(key_down=False)
    m.run_ms(2500)  # ainda dentro de loadmap_quiet (3 s)
    assert len(m.calls()) == n
    assert m.phase == "wait" and "mundo carregando" in m.log_text()


def test_loadmap_requires_resettle(mods):
    m = mods(cfg=ATIVO)
    m.until_ready()
    m.loadmap()
    m.run_ms(3000)
    assert m.phase == "wait"
    m.until_ready(limit_ms=m.ms + 10000)


def test_exception_in_engine_call_does_not_break_loop(mods):
    m = mods(cfg=ATIVO, attach_raises=True)
    m.until_ready()
    throw(m)
    assert "falhou: Shooter:AttachWeapon" in m.log_text()
    assert "Shooter:SetAiming" not in m.names()
    m.set(attach_raises=False)
    m.run_ms(300)
    assert m.phase == "ready"


def test_listen_host_uses_local_controller_holder(mods):
    m = mods(cfg=ATIVO, extra_remote_pc=True, active_pal=False)
    m.until_ready()
    throw(m)
    assert "Shooter:AttachWeapon" in m.names()


def test_engine_only_touched_on_game_thread(mods):
    m = mods(cfg=ATIVO, accept=NONE_OK)
    m.until_ready()
    throw(m)
    m.run_ms(8000)
    assert m.violations() == []


def test_mod_creates_no_globals(mods):
    m = mods(cfg=ATIVO, strict=True, accept=NONE_OK)  # _G estrito: global nova ou indefinida = erro
    m.until_ready()
    throw(m)
    m.run_ms(8000)
    assert "erro no job" not in m.log_text()


def test_log_is_capped(mods):
    m = mods(cfg={"max_log_lines": 5}, active_pal=True)
    m.until_ready()
    for _ in range(10):
        throw(m)
        m.run_ms(2500)
    assert len(m.logs()) == 5


# ------------------------------------------------------------ codigo-fonte

FORBIDDEN = [
    "StaticFindObject", "os.execute", "io.popen", "setlocale", "io.open", "io.write",
    "ReturnOtomoPalToHolder", "ChallengeCapture", "ActivatePalByHandle",
    "ActivateCurrentOtomo(", "ActivateCurrentOtomoFromBallNative(", "RegisterHook",
    "ChangeHate", "GetScreen", "ReadPixels", "keybd_event", "SendInput",
    "json", "JSON", "writefile", "NotifyBroadcast", "ShowNotification",
]


def _code_only(text: str) -> str:
    text = re.sub(r"--\[\[.*?\]\]", "", text, flags=re.S)
    return "\n".join(line.split("--", 1)[0] for line in text.splitlines())


@pytest.mark.parametrize("token", FORBIDDEN)
def test_source_has_no_forbidden_calls(token):
    code = _code_only((SCRIPTS / "main.lua").read_text(encoding="utf-8"))
    assert token not in code


def test_mod_files_are_ascii():
    for p in SCRIPTS.iterdir():
        p.read_text(encoding="ascii")


# ------------------------------------------------------------ troca de modo em jogo

def test_mode_from_config_not_from_previous_session(mods):
    m = mods(cfg=ATIVO)
    m.until_ready()
    m.toggle()
    m.run_ms(100)
    assert "MODO DESLIGADO" in m.log_text()
    m2 = mods(cfg=ATIVO)  # novo jogo: volta ao que o config diz (ligado)
    assert m2.api.S.dry is False and "MODO LIGADO" in m2.log_text()


def test_toggle_to_active_then_throws_for_real(mods):
    m = mods()
    m.until_ready()
    throw(m)
    assert m.mutating() == []
    m.toggle()
    m.run_ms(100)
    m.run_ms(2500)  # sai do cooldown do arremesso seco
    throw(m)
    assert CIS in m.throws()


def test_toggle_back_to_dry_stops_mutations(mods):
    m = mods(cfg=ATIVO)
    m.until_ready()
    m.toggle()
    m.run_ms(100)
    assert "MODO DESLIGADO" in m.log_text()
    n = len(m.throws())
    throw(m)
    assert len(m.throws()) == n


def test_toggle_mid_throw_is_deferred(mods):
    m = mods(cfg=ATIVO)
    m.until_ready()
    m.set(key_down=True)
    m.press()
    m.run_ms(300)
    assert m.phase == "aiming"
    m.toggle()
    m.run_ms(100)
    assert m.api.S.dry is False  # nao troca no meio da mira
    m.set(key_down=False)
    m.run_ms(4000)
    assert m.api.S.dry is True and "MODO DESLIGADO" in m.log_text()
    assert m.throws()[-1] == "Selector:TryEquipNowSelectedWeapon"  # arremesso terminou limpo


def test_default_keys_avoid_known_conflicts():
    text = (SCRIPTS / "config.lua").read_text(encoding="ascii")
    used = {"V", "Y", "J", "K", "L", "U", "H", "N", "O", "F6", "F7", "F8", "F9", "F10", "F11", "Q", "F", "R"}
    keys = dict(re.findall(r'^\s*(key|toggle_key)\s*=\s*"(\w+)"', text, flags=re.M))
    assert keys == {"key": "E", "toggle_key": "F3"} and not (set(keys.values()) & used)


# ------------------------------------------------------------ v0.3: E sempre deixa rastro

def test_every_press_logs_a_reason_in_each_phase(mods):
    m = mods(cfg={**ATIVO, "cooldown_ms": 3000})
    m.press(); m.run_ms(100)                      # iniciando
    assert "mod iniciando" in m.log_text()
    m.run_ms(1000)
    m.press(); m.run_ms(100)                      # assentando
    assert "mundo assentando" in m.log_text() or "esperando o jogador" in m.log_text()
    m.until_ready()
    m.loadmap(); m.press(); m.run_ms(100)         # carregando
    assert "mundo carregando (pronto" in m.log_text()
    m.until_ready(limit_ms=m.ms + 20000)
    throw(m)
    m.press(); m.run_ms(100)                      # esfera no ar ou intervalo
    assert "esfera ainda no ar" in m.log_text() or "intervalo entre arremessos" in m.log_text()


def test_press_count_equals_log_count(mods):
    m = mods(cfg=ATIVO, active_pal=True)
    for _ in range(3):
        m.press(); m.run_ms(200)
    m.until_ready()
    for _ in range(4):
        m.press(); m.run_ms(300)
    lines = [l for l in m.logs() if l.startswith("[PalThrowSummon] E ignorado") or "E aceito" in l]
    assert len(lines) == 7


def test_pronto_line_soon_after_world_loads(mods):
    m = mods(cfg={"start_delay_seconds": 10, "settle_seconds": 5, "loadmap_quiet_seconds": 10})
    m.run_ms(2000)
    m.loadmap()                                   # entrou no servidor aos 2 s
    m.until_ready(limit_ms=40000)
    assert m.ms <= 2000 + 10000 + 5000 + 2000     # carregamento + assentar + checagem
    assert any("pronto; MODO DESLIGADO" in l for l in m.logs())


def test_real_timings_ready_within_about_20s_of_world(mods):
    m = mods(cfg={"mode": "ativo", "start_delay_seconds": 10, "settle_seconds": 3, "loadmap_quiet_seconds": 8})
    m.run_ms(3000)
    m.loadmap()
    m.until_ready(limit_ms=40000)
    assert m.ms <= 3000 + 8000 + 3000 + 2000


def test_accept_line_shows_mode(mods):
    m = mods()
    m.until_ready()
    throw(m)
    assert "E aceito #1; MODO DESLIGADO" in m.log_text()


# ------------------------------------------------------------ v0.3: E do jogo x arremesso

def test_active_mode_takes_over_E_only_without_pal_out(mods):
    m = mods(cfg=ATIVO)
    m.until_ready()
    m.run_ms(600)
    assert m.flags() == [True]                    # sem Pal fora: E vira arremesso
    m.set(active_pal=True)
    m.run_ms(600)
    assert m.flags() == [True, False]             # Pal fora: E volta ao jogo (recolher)
    m.set(active_pal=False)
    m.run_ms(600)
    assert m.flags() == [True, False, True]


def test_dry_mode_never_touches_vanilla_E(mods):
    m = mods()
    m.until_ready()
    m.run_ms(3000)
    throw(m)
    assert m.flags() == []


def test_switch_to_dry_gives_E_back(mods):
    m = mods(cfg=ATIVO)
    m.until_ready()
    m.run_ms(600)
    m.toggle()
    m.run_ms(600)
    assert m.flags() == [True, False]


def test_loadmap_resets_takeover_and_reapplies(mods):
    m = mods(cfg=ATIVO)
    m.until_ready()
    m.run_ms(600)
    m.loadmap()
    m.run_ms(100)
    assert m.phase == "wait"
    m.until_ready(limit_ms=m.ms + 20000)
    m.run_ms(600)
    assert m.flags() == [True, True]              # controlador novo recebe de novo


def test_takeover_can_be_disabled(mods):
    m = mods(cfg={**ATIVO, "suppress_vanilla_summon": False})
    m.until_ready()
    m.run_ms(1000)
    throw(m)
    assert m.flags() == [] and CIS in m.throws()


def test_quick_tap_throws_straight(mods):
    m = mods(cfg=ATIVO)
    m.until_ready()
    m.set(key_down=False)                         # toque: ja soltou quando o job roda
    m.press()
    m.run_ms(1500)
    assert m.throws().count(CIS) == 2


# ------------------------------------------------------------ v0.4: 4 parametros

def test_dry_logs_expected_signatures(mods):
    m = mods()
    m.until_ready()
    throw(m)
    log = m.log_text()
    assert "[assinatura Shooter:ChangeIsShooting_ToServer(id, isShooting, bCanShootOnRelease, bRequestedThrowObject)]" in log
    assert "[assinatura Shooter:AttachWeapon(weapon, bSkipLocalControlCheck)]" in log
    assert "[assinatura Shooter:SetAiming(Priority, bIsAiming)]" in log
    assert "[assinatura Shooter:EndAim(bAllEndAim)]" in log
    assert "[assinatura Shooter:PullTrigger()]" in log
    assert "[assinatura LoadoutSelector:TryEquipNowSelectedWeapon()]" in log
    assert m.throws() == []


def test_mock_rejects_three_param_shot(mods):
    """O mock reproduz o erro do jogo real com a chamada antiga de 3 parametros."""
    m = mods()
    err = m.lua.eval("""function()
        MOCK.in_gt = true
        local pc = FindAllOf("PalPlayerController")[1]
        local ok, e = pcall(function() pc.Pawn.ShooterComponent:ChangeIsShooting_ToServer(1, true, false) end)
        MOCK.in_gt = false
        return e
    end""")()
    assert "UFunction expected 4 parameters, received 3" in str(err)


def test_mock_server_ignores_false_flag_like_the_exe(mods):
    """Reproduz a v0.4: so rpc_false -> chamadas aceitas, nenhuma esfera."""
    m = mods(cfg={**ATIVO, "variants": "rpc_false", "auto_off_after": 0})
    m.until_ready()
    throw(m)
    m.run_ms(3000)
    assert "funcionou" not in m.log_text() and "UFunction expected" not in m.log_text()
    assert "nenhum Pal depois de 1 disparo(s)" in m.log_text()


# ------------------------------------------------------------ v0.5: tentativas num mesmo E

def run_all(m, extra_ms=9000):
    throw(m)
    m.run_ms(extra_ms)


def test_falls_back_to_game_click_when_rpc_true_rejected(mods):
    m = mods(cfg=ATIVO, accept={"jogo": True, "rpc_true": False, "rpc_false": False})
    m.until_ready()
    run_all(m)
    names = m.throws()
    i = names.index("Shooter:PullTrigger")
    assert names[i + 1] == "Shooter:ReleaseTrigger"
    assert names.count(CIS) == 2                  # so a tentativa 1 (apertar/soltar)
    assert ": tentativa 2 (jogo)" in m.log_text()
    assert "tentativa 1 (rpc_true) sem esfera e sem Pal" in m.log_text()


def test_falls_back_to_false_flag_last(mods):
    m = mods(cfg=ATIVO, accept={"jogo": False, "rpc_true": False, "rpc_false": True})
    m.until_ready()
    run_all(m)
    sh = shots(m)
    assert [c[4] for c in sh] == [True, True, False, False]
    assert ": tentativa 3 (rpc_false)" in m.log_text()


def test_stops_at_first_success(mods):
    m = mods(cfg=ATIVO, accept={"jogo": True, "rpc_true": True, "rpc_false": True})
    m.until_ready()
    run_all(m)
    assert "Shooter:PullTrigger" not in m.names()
    assert m.names().count(CIS) == 2


def test_weapon_stays_attached_between_variants_and_restored_once(mods):
    m = mods(cfg=ATIVO, accept={"jogo": True, "rpc_true": False, "rpc_false": False})
    m.until_ready()
    run_all(m)
    names = m.throws()
    assert names.count("Shooter:AttachWeapon") == 1
    assert names.count("Selector:TryEquipNowSelectedWeapon") == 1
    assert names[-1] == "Selector:TryEquipNowSelectedWeapon"


def test_all_variants_fail_logs_state_and_frees(mods):
    m = mods(cfg={**ATIVO, "auto_off_after": 0}, accept=NONE_OK)
    m.until_ready()
    run_all(m)
    log = m.log_text()
    assert "nenhum Pal depois de 3 disparo(s)" in log
    assert "estado[antes]:" in log and "estado[falhou]:" in log
    assert m.phase == "ready"
    assert m.throws()[-1] == "Selector:TryEquipNowSelectedWeapon"
    assert m.throws().count("Selector:TryEquipNowSelectedWeapon") == 1


def test_state_line_has_real_values(mods):
    m = mods(cfg={**ATIVO, "auto_off_after": 0}, accept=NONE_OK)
    m.until_ready()
    run_all(m)
    line = next(l for l in m.logs() if "estado[antes]" in l)
    for part in ("autoridade=true", "arma=BP_Bow_C_1", "armaEhEsfera=nao", "esfera=BP_ThrowPalWeapon_C_1",
                 "tipo=1", "cooldown=false", "vazia=false", "balas=1", "palFora=false", "podeMirar=true"):
        assert part in line, (part, line)
    fail = next(l for l in m.logs() if "estado[falhou]" in l)
    assert "armaEhEsfera=sim" in fail


def test_state_reads_call_no_mutating_function(mods):
    m = mods(cfg={**ATIVO, "auto_off_after": 0}, accept=NONE_OK)
    m.until_ready()
    run_all(m)
    # tudo que mudou estado foi o roteiro: anexar, mirar, 3 tentativas, devolver
    assert sorted(set(m.throws())) == sorted({
        "Shooter:AttachWeapon", "Shooter:SetAiming", "Shooter:EndAim", CIS,
        "Shooter:PullTrigger", "Shooter:ReleaseTrigger", "Selector:TryEquipNowSelectedWeapon"})


def test_after_release_line_logged_per_variant(mods):
    m = mods(cfg={**ATIVO, "auto_off_after": 0}, accept=NONE_OK)
    m.until_ready()
    run_all(m)
    log = m.log_text()
    for n in ("rpc_true", "jogo", "rpc_false"):
        assert "apos " + n + ": atirando=" in log


def test_auto_off_after_two_failed_presses_gives_E_back(mods):
    m = mods(cfg={**ATIVO, "auto_off_after": 2}, accept=NONE_OK)
    m.until_ready()
    m.run_ms(600)
    run_all(m)
    assert m.api.S.dry is False
    m.run_ms(2500)
    run_all(m)
    assert m.api.S.dry is True and "desligado sozinho" in m.log_text()
    m.run_ms(1000)
    assert m.flags()[-1] is False                 # E do jogo devolvido


def test_success_resets_fail_streak(mods):
    m = mods(cfg={**ATIVO, "auto_off_after": 2}, accept=NONE_OK)
    m.until_ready()
    run_all(m)
    m.set(accept={"jogo": False, "rpc_true": True, "rpc_false": False}, pal_spawned=False)
    m.run_ms(2500)
    run_all(m)
    assert m.api.S.fail_streak == 0 and m.api.S.dry is False


def test_pal_out_before_next_variant_stops_without_firing_again(mods):
    m = mods(cfg=ATIVO, accept=NONE_OK, ball_ticks=0)
    m.until_ready()
    m.set(key_down=True)
    m.press()
    m.run_ms(400)
    m.set(key_down=False)
    m.run_ms(300)
    m.set(pal_spawned=True)                       # o servidor invocou sem a esfera aparecer
    m.run_ms(4000)
    assert "Shooter:PullTrigger" not in m.names()
    assert "funcionou" in m.log_text()


def test_weapon_swapped_between_variants_aborts_safely(mods):
    m = mods(cfg=ATIVO, accept=NONE_OK)
    m.until_ready()
    m.set(key_down=True)
    m.press()
    m.run_ms(400)
    m.set(key_down=False)
    m.run_ms(300)
    m.lua.execute("MOCK.cur_weapon = nil")        # o jogo trocou a arma
    m.run_ms(3000)
    log = m.log_text()
    assert "a arma na mao nao e a esfera do Pal; nao dispara" in log
    assert "Shooter:PullTrigger" not in m.names()
    assert m.phase == "ready" and m.throws()[-1] == "Selector:TryEquipNowSelectedWeapon"


def test_press_error_moves_to_next_variant_and_releases(mods):
    m = mods(cfg=ATIVO, fail={CIS: True})
    m.until_ready()
    run_all(m, 3000)
    names = m.throws()
    first = names.index(CIS)
    assert names[first + 1] == CIS                # solta por garantia
    assert names[first + 2] == "Shooter:PullTrigger"
    assert "passando para a proxima" in m.log_text()
    assert ": tentativa 2 (jogo)" in m.log_text()


def test_error_on_every_variant_aborts_with_cleanup(mods):
    m = mods(cfg=ATIVO, fail={CIS: True, "Shooter:PullTrigger": True})
    m.until_ready()
    run_all(m, 3000)
    log = m.log_text()
    assert "arremesso abortado no passo rpc_false (apertar)" in log and "livre de novo" in log
    assert m.phase == "ready" and m.throws()[-1] == "Selector:TryEquipNowSelectedWeapon"


@pytest.mark.parametrize("bad, cleanup", [
    ("Shooter:EndAim", ["Selector:TryEquipNowSelectedWeapon"]),
    ("Shooter:SetAiming", ["Shooter:EndAim", "Selector:TryEquipNowSelectedWeapon"]),
])
def test_failed_step_aborts_with_cleanup_and_frees_mod(mods, bad, cleanup):
    m = mods(cfg=ATIVO)
    m.until_ready()
    m.set(fail={bad: True})
    m.set(key_down=True)
    m.press()
    m.run_ms(400)
    m.set(key_down=False)
    m.run_ms(200)
    log = m.log_text()
    assert "arremesso abortado no passo" in log and "livre de novo" in log
    assert m.phase == "ready"
    assert "esfera ainda no ar" not in log and "resultado:" not in log
    first = m.names().index(bad)
    after = [n for n in m.names()[first + 1:] if n in MUTATING and n != "PC:SetDisableThrowPalFlag"]
    assert after == cleanup


def test_failed_release_aborts(mods):
    m = mods(cfg=ATIVO, accept=NONE_OK)
    m.until_ready()
    m.set(key_down=True)
    m.press()
    m.run_ms(400)
    m.set(key_down=False)
    m.run_ms(50)                                  # apertou; o "soltar" falha
    m.set(fail={CIS: True})
    m.run_ms(300)
    assert "passo rpc_true (soltar)" in m.log_text()
    assert m.phase == "ready" and m.throws()[-1] == "Selector:TryEquipNowSelectedWeapon"


def test_new_press_works_right_after_total_failure(mods):
    m = mods(cfg={**ATIVO, "auto_off_after": 0}, accept=NONE_OK)
    m.until_ready()
    run_all(m)
    assert m.phase == "ready"
    m.set(accept={"jogo": False, "rpc_true": True, "rpc_false": False})
    n = m.names().count("Shooter:AttachWeapon")
    throw(m)
    assert m.names().count("Shooter:AttachWeapon") == n + 1
    m.run_ms(1000)
    assert "esfera em (990, 1990, 40)" in m.log_text()


def test_no_projectile_does_not_wait_track_ms(mods):
    m = mods(cfg={**ATIVO, "auto_off_after": 0}, accept=NONE_OK)
    m.until_ready()
    throw(m, 400)
    m.run_ms(3 * (150 + 2000) + 500)
    assert "nenhum Pal depois de 3 disparo(s)" in m.log_text()
    assert "esfera em ?" not in m.log_text()
    assert m.phase == "ready"


def test_eight_presses_like_owner_never_get_stuck(mods):
    m = mods(cfg={**ATIVO, "auto_off_after": 0}, accept=NONE_OK)
    m.until_ready()
    for _ in range(8):
        run_all(m)
        m.run_ms(2500)
        assert m.phase in ("ready", "cooldown")
    assert m.names().count("Shooter:AttachWeapon") == 8


@pytest.mark.parametrize("spec, expected", [
    ("rpc_true,jogo,rpc_false", ["rpc_true", "jogo", "rpc_false"]),
    ("jogo", ["jogo"]),
    ("rpc_true, rpc_true, jogo, rpc_false, jogo", ["rpc_true", "rpc_true", "jogo", "rpc_false"]),
    ("lixo,,", ["jogo", "rpc_true"]),
])
def test_variant_list_parsing_caps_at_four(mods, spec, expected):
    m = mods(cfg={"variants": spec})
    m.until_ready()
    throw(m)
    mapped = []
    for line in [l for l in m.logs() if re.search(r"tentativa \d+: ", l)]:
        if "bRequestedThrowObject=true" in line:
            mapped.append("rpc_true")
        elif "bRequestedThrowObject=false" in line:
            mapped.append("rpc_false")
        else:
            mapped.append("jogo")
    assert mapped == expected


def test_max_four_attempts_per_press(mods):
    m = mods(cfg={**ATIVO, "auto_off_after": 0, "variants": "jogo,jogo,jogo,jogo,jogo,jogo"}, accept=NONE_OK)
    m.until_ready()
    run_all(m, 12000)
    assert m.names().count("Shooter:PullTrigger") == 4


# ------------------------------------------------------------ log fixo ate 10 KB

def test_log_never_exceeds_10kb_under_worst_case(mods):
    m = mods(cfg={**ATIVO, "auto_off_after": 0}, accept=NONE_OK)
    m.until_ready()
    for _ in range(20):
        run_all(m)
        m.run_ms(2500)
    assert sum(len(l) for l in m.logs()) <= 10000


def test_default_log_cap_is_10kb():
    text = (SCRIPTS / "config.lua").read_text(encoding="ascii")
    assert int(re.search(r"max_log_bytes\s*=\s*(\d+)", text).group(1)) <= 10000


def test_result_lines_survive_when_verbose_budget_is_spent(mods):
    m = mods(cfg={**ATIVO, "auto_off_after": 0, "max_log_bytes": 3000}, accept=NONE_OK)
    m.until_ready()
    for _ in range(6):
        run_all(m)
        m.run_ms(2500)
    # linhas normais param em 85% do teto; as de falha ainda cabem depois
    assert any("nenhum Pal depois de" in l for l in m.logs()[-3:])
    assert sum(len(l) for l in m.logs()) <= 3000


# ------------------------------------------------------------ v0.6: arremesso vazio e log compacto

def test_empty_throw_is_retried_once_and_then_works(mods):
    m = mods(cfg=ATIVO, empty_shots=1)
    m.until_ready()
    run_all(m, 8000)
    log = m.log_text()
    assert "arremesso vazio" in log and "refazendo o disparo rpc_true" in log
    assert "funcionou #1: tentativa 1 (rpc_true), disparo 2" in log
    assert m.names().count(CIS) == 4 and "Shooter:PullTrigger" not in m.names()
    assert m.throws().count("Selector:TryEquipNowSelectedWeapon") == 1


def test_always_empty_gives_up_and_frees_never_stuck(mods):
    m = mods(cfg={**ATIVO, "auto_off_after": 0}, empty_shots=99)
    m.until_ready()
    run_all(m, 14000)
    log = m.log_text()
    assert "nenhum Pal depois de 2 disparo(s)" in log and "Shooter:PullTrigger" not in m.names()
    assert m.phase == "ready" and "esfera ainda no ar" not in log
    assert m.throws()[-1] == "Selector:TryEquipNowSelectedWeapon"
    m.set(empty_shots=0, pal_spawned=False)
    throw(m)
    m.run_ms(500)
    assert log.count("funcionou") == 0 and "funcionou #2" in m.log_text()


def test_weapon_given_back_only_after_pal_appears(mods):
    m = mods(cfg=ATIVO, ball_ticks=20)
    m.until_ready()
    m.set(key_down=True)
    m.press()
    m.run_ms(400)
    m.set(key_down=False)
    m.run_ms(500)                                  # disparou, esfera voando, Pal ainda nao
    assert CIS in m.names() and "Selector:TryEquipNowSelectedWeapon" not in m.names()
    m.run_ms(1500)
    assert "Selector:TryEquipNowSelectedWeapon" in m.names() and "funcionou #1" in m.log_text()


def test_ball_seen_without_pal_is_not_success(mods):
    m = mods(cfg={**ATIVO, "auto_off_after": 0}, empty_shots=99)
    m.until_ready()
    m.set(key_down=True)
    m.press()
    m.run_ms(400)
    m.set(key_down=False)
    m.run_ms(600)
    assert "funcionou" not in m.log_text()


def test_ball_at_origin_is_reported_unknown(mods):
    m = mods(cfg=ATIVO, ball_pos={"X": 0, "Y": 0, "Z": 0})
    m.until_ready()
    throw(m)
    m.run_ms(1000)
    assert "(0, 0, 0)" not in m.log_text() and "esfera em ?" in m.log_text()


def test_accept_line_names_selected_pal_and_state(mods):
    m = mods(cfg=ATIVO)
    m.until_ready()
    throw(m)
    line = next(l for l in m.logs() if "E aceito #1" in l)
    assert "Pal=BP_HorseKing_C_7 slot=0 []" in line, line


def test_ignored_line_names_pal_too(mods):
    m = mods(cfg=ATIVO, active_pal=True)
    m.until_ready()
    throw(m)
    assert any("ja ha um Pal fora" in l and "Pal=BP_HorseKing_C_7 slot=0 [fora,ativo]" in l for l in m.logs())


def test_successful_throw_costs_few_lines(mods):
    m = mods(cfg=ATIVO)
    m.until_ready()
    m.run_ms(1000)
    n = len(m.logs())
    throw(m)
    m.run_ms(1000)
    new = m.logs()[n:]
    assert len(new) <= 3, new
    assert not any(">> " in l or "estado[" in l for l in new)


def test_thirty_successful_throws_all_logged_within_10kb(mods):
    m = mods(cfg=ATIVO)
    m.until_ready()
    for i in range(30):
        m.set(pal_spawned=False, active_pal=False)
        throw(m)
        m.run_ms(2500)
    text = m.log_text()
    assert "funcionou #30" in text
    assert sum(len(l) for l in m.logs()) <= 10000


def test_failure_writes_steps_and_state_for_diagnosis(mods):
    m = mods(cfg={**ATIVO, "auto_off_after": 0}, accept=NONE_OK)
    m.until_ready()
    run_all(m)
    log = m.log_text()
    i = log.index("falhou #1: nenhum Pal")
    assert ">> " in log[i:] and "estado[antes]" in log[i:] and "estado[falhou]" in log[i:]


def test_pal_out_during_retry_wait_stops_without_second_shot(mods):
    m = mods(cfg=ATIVO, empty_shots=1)
    m.until_ready()
    m.set(key_down=True)
    m.press()
    m.run_ms(400)
    m.set(key_down=False)
    m.run_ms(300)
    m.set(pal_spawned=True)                        # o Pal sai atrasado
    m.run_ms(3000)
    assert m.names().count(CIS) == 2 and "funcionou #1" in m.log_text()


def test_refused_press_gives_E_back_to_game_then_takes_it_again(mods):
    m = mods(cfg=ATIVO, can_aim=False)
    m.until_ready()
    m.run_ms(600)
    assert m.flags() == [True]
    m.press()
    m.run_ms(600)
    assert m.flags() == [True, False] and "E devolvido ao jogo por 5 s" in m.log_text()
    m.set(can_aim=True)
    m.run_ms(5000)
    assert m.flags() == [True, False, True]


def test_pal_out_refusal_does_not_trigger_giveback(mods):
    m = mods(cfg=ATIVO, active_pal=True)
    m.until_ready()
    m.run_ms(600)
    m.press()
    m.run_ms(600)
    assert "E devolvido ao jogo por" not in m.log_text()



# ------------------------------------------------------------ v0.7: um arremesso por E (PlayerId real)

V07 = {"mode": "ativo", "variants": None, "empty_retries": None}


def test_default_throw_uses_game_click_once_no_echo(mods):
    m = mods(cfg=V07)
    m.until_ready()
    throw(m)
    m.run_ms(1000)
    names = m.throws()
    assert names.count("Shooter:PullTrigger") == 1 and names.count("Shooter:ReleaseTrigger") == 1
    assert CIS not in names
    assert m.m.echoes == 0
    assert "esferas=1" in m.log_text() and "ALERTA" not in m.log_text()


def test_fallback_rpc_uses_real_player_id_so_no_local_echo(mods):
    m = mods(cfg=V07, accept={"jogo": False, "rpc_true": True, "rpc_false": False})
    m.until_ready()
    run_all(m, 6000)
    sh = shots(m)
    assert [c[1] for c in sh] == [256, 256] and [c[4] for c in sh] == [True, True]
    assert m.m.echoes == 0 and "funcionou #1: tentativa 2 (rpc_true)" in m.log_text()


def test_counter_id_would_echo_in_mock_like_v06(mods):
    """Regressao da v0.6: id diferente do PlayerId = o cliente arremessa de novo (2 esferas)."""
    m = mods(cfg={**V07, "variants": "rpc_true"})
    m.until_ready()
    m.lua.execute("MOCK.player_id = 999")           # PlayerId lido != id enviado? nao: o mod le 999
    throw(m)
    m.run_ms(1000)
    assert m.m.echoes == 0                          # o mod manda o PlayerId que leu
    m2 = mods(cfg=V07)
    err = m2.lua.eval("""function()
        MOCK.in_gt = true
        local pc = FindAllOf("PalPlayerController")[1]
        pc.Pawn.ShooterComponent:AttachWeapon(pc.Pawn.LoadoutSelectorComponent.ThrowOtomoPalWeapon, false)
        pc.Pawn.ShooterComponent:ChangeIsShooting_ToServer(1, true, false, true)
        MOCK.in_gt = false
        return MOCK.echoes
    end""")()
    assert err == 1                                 # contador (v0.6) -> eco -> segundo arremesso


def test_no_player_id_means_no_rpc(mods):
    m = mods(cfg={**V07, "auto_off_after": 0}, accept={"jogo": False, "rpc_true": True, "rpc_false": False})
    m.lua.execute("MOCK.player_id = nil")
    m.until_ready()
    run_all(m, 6000)
    assert CIS not in m.names() and "sem PlayerId legivel" in m.log_text()
    assert m.phase == "ready"


def test_native_click_during_window_is_flagged_and_mod_fires_nothing_more(mods):
    m = mods(cfg=V07, ball_ticks=12)
    m.until_ready()
    m.set(key_down=True)
    m.press()
    m.run_ms(400)
    m.set(key_down=False)
    m.run_ms(300)
    m.lua.execute("MOCK_NATIVE_CLICK()")           # o jogo arremessa sozinho com a esfera na mao
    m.run_ms(3000)
    assert m.names().count("Shooter:PullTrigger") == 1 and CIS not in m.names()
    assert "esferas=2 (ALERTA" in m.log_text()


def test_empty_throw_with_defaults_never_fires_again(mods):
    m = mods(cfg={**V07, "auto_off_after": 0}, empty_shots=99)
    m.until_ready()
    run_all(m, 8000)
    assert m.names().count("Shooter:PullTrigger") == 1 and CIS not in m.names()
    assert "arremesso vazio" in m.log_text() and "refazendo" not in m.log_text()
    assert m.phase == "ready" and m.throws()[-1] == "Selector:TryEquipNowSelectedWeapon"


def test_no_ball_no_pal_then_fallback_once(mods):
    m = mods(cfg={**V07, "auto_off_after": 0}, accept=NONE_OK)
    m.until_ready()
    run_all(m, 8000)
    assert m.names().count("Shooter:PullTrigger") == 1 and m.names().count(CIS) == 2
    assert "nenhum Pal depois de 2 disparo(s)" in m.log_text()


def test_default_config_order_is_game_click_first():
    text = (SCRIPTS / "config.lua").read_text(encoding="ascii")
    assert re.search(r'variants\s*=\s*"jogo,rpc_true"', text)
    assert re.search(r"empty_retries\s*=\s*0", text)


# ------------------------------------------------------------ v0.8: arma volta ao fim da animacao

TEQ = "Selector:TryEquipNowSelectedWeapon"


def _aim_release(m, hold_ms=400):
    m.set(key_down=True)
    m.press()
    m.run_ms(hold_ms)
    m.set(key_down=False)


def test_weapon_returns_at_animation_end_before_pal(mods):
    m = mods(cfg=V07, ball_ticks=30, anim_ticks=4)
    m.until_ready()
    _aim_release(m)
    m.run_ms(600)                                   # montagem acabou, esfera ainda voando, Pal nao
    assert m.names().count(TEQ) == 1
    assert m.m.ball_left > 0                        # a esfera ja estava (e segue) no ar
    assert "funcionou" not in m.log_text()
    m.run_ms(3000)
    text = m.log_text()
    assert "funcionou #1" in text and "arma: fim da animacao" in text and "AM_Throw_PalSphere" in text
    assert m.names().count(TEQ) == 1                # nada de pegar a esfera de novo


def test_no_restore_before_ball_exists_and_animation_ends(mods):
    m = mods(cfg=V07, ball_ticks=30, anim_ticks=4)
    m.until_ready()
    _aim_release(m)
    m.run_ms(60)
    names = m.names()
    i_pull = names.index("Shooter:PullTrigger")
    assert TEQ not in names[:i_pull + 1]            # nunca antes do disparo
    m.run_ms(600)
    calls = m.names()
    assert calls.index(TEQ) > calls.index("Shooter:ReleaseTrigger")


def test_no_ball_in_hand_after_animation_only_one_shot(mods):
    m = mods(cfg=V07, ball_ticks=30, anim_ticks=4)
    m.until_ready()
    _aim_release(m)
    m.run_ms(5000)
    names = m.names()
    assert names.count("Shooter:PullTrigger") == 1 and CIS not in names
    after = names[names.index(TEQ) + 1:]
    assert "Shooter:AttachWeapon" not in after      # a esfera nao volta para a mao
    assert m.m.echoes == 0 and "esferas=1" in m.log_text() and "ALERTA" not in m.log_text()


def test_unreadable_montage_falls_back_to_pal_out(mods):
    m = mods(cfg=V07, ball_ticks=20, anim_ticks=4, anim_readable=False)
    m.until_ready()
    _aim_release(m)
    m.run_ms(500)
    assert TEQ not in m.names()                     # sem montagem lida: espera o Pal
    m.run_ms(3000)
    assert m.names().count(TEQ) == 1 and "arma: Pal fora" in m.log_text()


def test_no_montage_seen_falls_back_to_pal_out(mods):
    m = mods(cfg=V07, ball_ticks=20, anim_ticks=0)
    m.until_ready()
    _aim_release(m)
    m.run_ms(500)
    assert TEQ not in m.names()
    m.run_ms(3000)
    assert m.names().count(TEQ) == 1 and "arma: Pal fora" in m.log_text()


def test_empty_throw_with_montage_never_fires_again(mods):
    m = mods(cfg={**V07, "auto_off_after": 0}, empty_shots=99, anim_ticks=4)
    m.until_ready()
    _aim_release(m)
    m.run_ms(8000)
    assert m.names().count("Shooter:PullTrigger") == 1 and CIS not in m.names()
    assert m.names().count(TEQ) == 1 and m.phase == "ready"


def test_stale_balls_from_earlier_throws_do_not_count(mods):
    m = mods(cfg=V07, stale_balls=2, anim_ticks=4, ball_ticks=12)
    m.until_ready()
    _aim_release(m)
    m.run_ms(4000)
    text = m.log_text()
    assert "funcionou #1" in text and "esferas=1" in text and "ALERTA" not in text


def test_stale_balls_alone_are_not_a_throw(mods):
    m = mods(cfg={**V07, "auto_off_after": 0}, stale_balls=2, empty_shots=99, anim_ticks=4)
    m.until_ready()
    _aim_release(m)
    m.run_ms(6000)
    assert "funcionou" not in m.log_text() and "ALERTA" not in m.log_text()


def test_thirty_throws_with_animation_return_stay_within_10kb(mods):
    m = mods(cfg=V07, anim_ticks=4, ball_ticks=12)
    m.until_ready()
    for _ in range(30):
        m.set(pal_spawned=False, active_pal=False)
        _aim_release(m)
        m.run_ms(3000)
    text = m.log_text()
    assert "funcionou #30" in text and "arma: fim da animacao" in text
    assert sum(len(l) for l in m.logs()) <= 10000
