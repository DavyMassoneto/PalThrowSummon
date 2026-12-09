# PalThrowSummon

UE4SS Lua mod for Palworld: **throw a captured Pal's sphere and the Pal is summoned where the sphere lands**,
like the old summon mechanic.

> **Unofficial mod, work in progress.** Not affiliated with or endorsed by Pocketpair.
> It has only been tested by the author on a single friends' server. A server may refuse the throw.
> Using it on third-party servers is **at your own risk** (anti-cheat such as PalDefender, server rules).

[Português (PT-BR)](#português-pt-br) · [Known issues](KNOWN_ISSUES.md) · [License (MIT)](LICENSE)

## What it does
- Hold **E** (the game's summon key) to aim, release to throw the selected Pal's sphere. A quick tap throws straight ahead.
- The Pal appears where the sphere lands. The flight and the summon are done by the game's own throw weapon and projectile;
  the mod only equips that weapon, aims, fires through the game's normal shooting path and gives your previous weapon back.
- **F3** turns the mod off/on in game (not saved; the mod starts **on** every time the game opens).
  When off, E behaves exactly like the vanilla game.
- If you already have a Pal out, E works as in the vanilla game (recalls the Pal).
- The mod becomes ready a few seconds (~11–15 s) after the world finishes loading. Before that, E behaves as in the vanilla game.
- The mod does not send keys, does not read the screen, does not touch your inventory and does not write any file.
  It only writes a few lines to `UE4SS.log` (capped at 10 KB per session).

## Requirements
- Palworld (Steam, Windows). Tested game version: the patch released on **2026-12-09**.
  Function names change between game patches, so a newer patch can break the mod.
- **UE4SS Experimental for Palworld** (package `UE4SSExperimentalPW`, v4.0.0), installed through Palworld's `Mods` folder
  (`Palworld\Mods\NativeMods\UE4SS\`). It is the same UE4SS used by other Lua mods such as PWProjection.
- Only the player who wants to throw needs the mod. Other players see the sphere and the Pal through normal replication.
  Nothing is installed on the server.

## Installation
1. Close the game.
2. Download `PalThrowSummon-v0.8.0.zip` from the [Releases](../../releases) page (or clone this repository).
3. Copy the `PalThrowSummon` folder to
   `<Steam library>\steamapps\common\Palworld\Mods\NativeMods\UE4SS\Mods\`
   so that you have `...\UE4SS\Mods\PalThrowSummon\Scripts\main.lua` and `config.lua`.
4. Open `...\UE4SS\Mods\mods.txt` and add this line (anywhere above the end of the list):
   ```
   PalThrowSummon : 1
   ```
5. Start the game, join your world, wait ~15 s, select a Pal in your party and hold/release **E**.

Settings (keys, timings) are in `PalThrowSummon\Scripts\config.lua`. Keep that file ASCII-only.

## Uninstall
1. Close the game.
2. Delete the folder `...\UE4SS\Mods\PalThrowSummon`.
3. In `...\UE4SS\Mods\mods.txt`, delete the line `PalThrowSummon : 1` (or change it to `PalThrowSummon : 0`).

## Reporting problems
Open an [issue](../../issues) with:
- what you did and what happened (e.g. "sphere flew but no Pal appeared");
- the game version and whether you play solo, hosted or on a dedicated server (do not post the server name or address);
- the lines of `UE4SS.log` that start with `[PalThrowSummon]`
  (file: `...\Mods\NativeMods\UE4SS\UE4SS.log`). Remove any personal data before posting.

## Running the tests
The tests run the real `main.lua` in Lua 5.4 (through [lupa](https://pypi.org/project/lupa/)) against a simulated UE4SS (`tests/ue4ss_mock.lua`).
They never touch the game folder.
```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install pytest lupa
.\.venv\Scripts\python.exe -m pytest
```
Temporary files go to `.tmp/` inside the repository (ignored by git).

## Docs
- [docs/DESENHO.md](docs/DESENHO.md): design, state machine, client vs. server (Portuguese).
- [docs/PESQUISA.md](docs/PESQUISA.md): research notes on how the game summons and throws (Portuguese).

## Credits
Idea informed by earlier community mods that restored the throw (Better Pal Summoning / Pal Sphere Throw by ItsZiliya,
Full Sphere Summon). No code from them is included here. Function signatures were checked against the public
[PalworldModdingKit](https://github.com/localcc/PalworldModdingKit) headers.

---

## Português (PT-BR)

Mod Lua (UE4SS) para Palworld: **arremesse a esfera de um Pal capturado e o Pal é invocado onde a esfera cai**,
como na mecânica antiga de invocação.

> **Mod não oficial, em evolução.** Sem ligação nem aval da Pocketpair.
> Foi testado pelo autor apenas em um servidor de amigos. O servidor pode recusar o arremesso.
> O uso em servidores de terceiros é **por sua conta e risco** (anti-cheat como o PalDefender, regras do servidor).

### O que faz
- Segure **E** (a tecla de invocar Pal do jogo) para mirar e solte para arremessar a esfera do Pal selecionado.
  Um toque rápido arremessa reto para a frente.
- O Pal aparece onde a esfera cai. O voo e a invocação são feitos pela própria arma de arremesso e pelo projétil do jogo;
  o mod só equipa essa arma, mira, dispara pelo caminho normal de tiro do jogo e devolve a arma anterior.
- **F3** desliga/religa o mod em jogo (não é salvo; o mod começa **ligado** sempre que o jogo abre).
  Desligado, o E funciona exatamente como no jogo normal.
- Com um Pal já fora, o E funciona como no jogo normal (recolhe o Pal).
- O mod fica pronto alguns segundos (~11–15 s) depois que o mundo termina de carregar. Antes disso, o E é o do jogo normal.
- O mod não envia teclas, não lê a tela, não mexe no inventário e não grava arquivo.
  Só escreve algumas linhas no `UE4SS.log` (até 10 KB por sessão).

### Requisitos
- Palworld (Steam, Windows). Versão do jogo testada: o patch de **2026-12-09**.
  Nomes de funções mudam entre patches; um patch novo pode quebrar o mod.
- **UE4SS Experimental para Palworld** (pacote `UE4SSExperimentalPW`, v4.0.0), instalado pela pasta `Mods` do Palworld
  (`Palworld\Mods\NativeMods\UE4SS\`). É o mesmo UE4SS usado por outros mods Lua, como o PWProjection.
- Só quem quer arremessar precisa do mod. Os outros jogadores veem a esfera e o Pal pela replicação normal.
  Nada é instalado no servidor.

### Instalação
1. Feche o jogo.
2. Baixe `PalThrowSummon-v0.8.0.zip` na página de [Releases](../../releases) (ou clone este repositório).
3. Copie a pasta `PalThrowSummon` para
   `<biblioteca Steam>\steamapps\common\Palworld\Mods\NativeMods\UE4SS\Mods\`
   de modo que fique `...\UE4SS\Mods\PalThrowSummon\Scripts\main.lua` e `config.lua`.
4. Abra `...\UE4SS\Mods\mods.txt` e acrescente a linha:
   ```
   PalThrowSummon : 1
   ```
5. Abra o jogo, entre no mundo, espere ~15 s, selecione um Pal do time e segure/solte **E**.

As configurações (teclas, tempos) ficam em `PalThrowSummon\Scripts\config.lua`. Use só ASCII nesse arquivo.

### Desinstalar
1. Feche o jogo.
2. Apague a pasta `...\UE4SS\Mods\PalThrowSummon`.
3. Em `...\UE4SS\Mods\mods.txt`, apague a linha `PalThrowSummon : 1` (ou troque para `PalThrowSummon : 0`).

### Reportar problemas
Abra uma [issue](../../issues) com:
- o que você fez e o que aconteceu (ex.: "a esfera voou mas o Pal não apareceu");
- a versão do jogo e se joga sozinho, hospedando ou em servidor dedicado (não publique nome nem endereço do servidor);
- as linhas do `UE4SS.log` que começam com `[PalThrowSummon]`
  (arquivo: `...\Mods\NativeMods\UE4SS\UE4SS.log`). Tire qualquer dado pessoal antes de publicar.

### Rodar os testes
Os testes rodam o `main.lua` real em Lua 5.4 (via [lupa](https://pypi.org/project/lupa/)) contra um UE4SS simulado
(`tests/ue4ss_mock.lua`). Nunca tocam a pasta do jogo.
```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install pytest lupa
.\.venv\Scripts\python.exe -m pytest
```
Arquivos temporários vão para `.tmp/` dentro do repositório (ignorado pelo git).

### Problemas conhecidos
Veja [KNOWN_ISSUES.md](KNOWN_ISSUES.md).
