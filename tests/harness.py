"""Roda o main.lua REAL do PalThrowSummon em Lua 5.4 (lupa) contra o UE4SS simulado.

O mod e copiado para um diretorio temporario dentro de .tmp do projeto, com um
config.lua de teste. Nada e escrito na pasta do jogo.
"""
from __future__ import annotations

import shutil
import tempfile
from pathlib import Path

import lupa.lua54 as lupa

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "PalThrowSummon" / "Scripts"
MOCK = Path(__file__).resolve().parent / "ue4ss_mock.lua"
TMP = ROOT / ".tmp"

MUTATING = {
    "Shooter:AttachWeapon", "Shooter:SetAiming", "Shooter:EndAim", "Shooter:ChangeIsShooting_ToServer",
    "Shooter:PullTrigger", "Shooter:ReleaseTrigger",
    "Selector:TryEquipNowSelectedWeapon", "Selector:AttachSpawnOtomoPalThrowWeapon_ToServer",
    "PC:SetDisableThrowPalFlag",
}
THROW = MUTATING - {"PC:SetDisableThrowPalFlag"}

FAST = {"start_delay_seconds": 1, "settle_seconds": 2, "loadmap_quiet_seconds": 3}
# Testes da maquina de tentativas (v0.5/v0.6) rodam com a ordem antiga; os da v0.7 passam
# None para usar o padrao real do main.lua.
MACHINE = {"variants": "rpc_true,jogo,rpc_false", "empty_retries": 1}


def _lua_value(v) -> str:
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    return '"' + str(v) + '"'


class Mod:
    def __init__(self, cfg: dict | None = None, strict: bool = True, **scenario):
        TMP.mkdir(exist_ok=True)
        self.dir = Path(tempfile.mkdtemp(prefix="pts_", dir=TMP))
        shutil.copy(SCRIPTS / "main.lua", self.dir / "main.lua")
        merged = {**FAST, **MACHINE, "mode": "seco", **(cfg or {})}
        merged = {k: v for k, v in merged.items() if v is not None}  # testes antigos partem do seco; o padrao real e ativo
        body = ",\n".join(f"  {k} = {_lua_value(v)}" for k, v in merged.items())
        (self.dir / "config.lua").write_text("return {\n" + body + "\n}\n", encoding="ascii")
        self.lua = lupa.LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute(MOCK.read_text(encoding="utf-8"))
        self.m = self.lua.globals().MOCK
        for k, v in scenario.items():
            self.m[k] = self.lua.table_from(v) if isinstance(v, dict) else v
        self.lua.globals().PTS_TEST = True
        if strict:
            self.lua.globals().MOCK_STRICT()
        src = (self.dir / "main.lua").read_text(encoding="utf-8")
        loader = self.lua.eval("function(src, name) return assert(load(src, name)) end")
        self.api = loader(src, "@" + str(self.dir / "main.lua"))()
        self.ms = 0

    # ------------------------------------------------------------ controle
    def set(self, **kw):
        for k, v in kw.items():
            self.m[k] = self.lua.table_from(v) if isinstance(v, dict) else v

    def run_ms(self, ms: int):
        tick = self.m.loop_fn
        step = int(self.api.CFG.tick_ms)
        for _ in range(max(1, ms // step)):
            tick()
            self.lua.globals().MOCK_PUMP()
            self.ms += step

    def until_ready(self, limit_ms: int = 20000):
        while self.phase != "ready" and self.ms < limit_ms:
            self.run_ms(50)
        assert self.phase == "ready", self.phase

    def press(self):
        self.m.binds[self.api.CFG.key]()

    def toggle(self):
        self.m.binds[self.api.CFG.toggle_key]()

    def loadmap(self):
        self.m.loadmap_fn()

    # ------------------------------------------------------------ leitura
    @property
    def phase(self) -> str:
        return self.api.S.phase

    def calls(self) -> list[tuple]:
        out = []
        for i in range(1, len(self.m.calls) + 1):
            c = self.m.calls[i]
            out.append(tuple(c[j] for j in range(1, len(c) + 1)))
        return out

    def names(self) -> list[str]:
        return [c[0] for c in self.calls()]

    def mutating(self) -> list[str]:
        return [n for n in self.names() if n in MUTATING]

    def throws(self) -> list[str]:
        return [n for n in self.names() if n in THROW]

    def flags(self) -> list:
        return [c[2] for c in self.calls() if c[0] == "PC:SetDisableThrowPalFlag"]

    def logs(self) -> list[str]:
        return [self.m.logs[i] for i in range(1, len(self.m.logs) + 1)]

    def log_text(self) -> str:
        return "".join(self.logs())

    def violations(self) -> list[str]:
        return [self.m.violations[i] for i in range(1, len(self.m.violations) + 1)]

    def close(self):
        shutil.rmtree(self.dir, ignore_errors=True)
