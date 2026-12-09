# Pesquisa: arremessar a esfera e o Pal aparecer onde ela cai

Data: 2026-12-09. Fontes só de leitura: headers públicos do PalworldModdingKit (localcc, commit
`e663245`, ago/2026), notícias do patch e páginas públicas de mods. Nenhum código do jogo ou de
outros mods foi copiado para este repositório.

## 1. O que mudou no jogo
- Patch **v0.3.11 (30/11/2024)**: a Pocketpair tirou o "arremessar a esfera para invocar"; o
  Pal passou a aparecer sempre ao lado do jogador. A captura por arremesso continuou.
- O código da mecânica antiga **continua no jogo**:
  - `UPalLoadoutSelectorComponent.ThrowOtomoPalWeapon` (arma de arremessar Pal) e
    `ThrowOtomoPalWeaponClass`, mais o RPC `AttachSpawnOtomoPalThrowWeapon_ToServer(issuerID, IsAttach, ShouldEquipDummyWeapon)`.
  - Projétil `/Game/Pal/Blueprint/Weapon/Bullet/BP_ThrowPal_ThrowObject.BP_ThrowPal_ThrowObject_C`
    (evento `OnHit`), usado por mods atuais.
  - `UPalOtomoHolderComponentBase.ActivateCurrentOtomoFromBallNative(FTransform ballTransform, AActor* hitTarget)`:
    a invocação "a partir da bola", evento implementado em Blueprint.
  - `GetEnemyWhenOtomoThrow(FVector OtomoAppearedLocation)`, `PalGameSetting.ConsumStamina_PalThrow`,
    `ThrowPalBattleRadius`, `ThrowPalWorkRadius`, ação de entrada `ThrowPal` (tecla E) no `DefaultInput.ini`.

## 2. Como o jogo invoca o Pal hoje (send out)
- Componente: `UPalOtomoHolderComponentBase` (no Blueprint: `BP_OtomoPalHolderComponent_C`), dono = PlayerController.
  - Seleção do slot: `SetSelectOtomoID(Index)` → `SetSelectOtomoID_ToServer` → `_ToALL`; `GetSelectedOtomoID()`.
  - Slot → Pal: `GetOtomoIndividualHandle(SlotIndex)` devolve o `UPalIndividualCharacterHandle`; o
    `CharacterContainer` (replicado) guarda os slots.
  - Invocar: `ActivateCurrentOtomoNearThePlayer_ToServer()` (RPC sem posição) → no servidor
    `ActivateCurrentOtomoNearThePlayer()` → `ActivateCurrentOtomo(FTransform)` com
    `GetTransform_SpawnPalNearTrainer()`. Também existe `ActivatePalByHandle(handle, Location, Rotation, bKeep)`.
  - Recolher: `InactivateCurrentOtomo()`, `PalUtility.ReturnOtomoPalToHolder(Controller)`.
  - Leitura: `TryGetSpawnedOtomo()`, `IsDeadSelectedOtomo()`, `IsActivatedSelectOtomo()`.
- **Ponto-chave para multiplayer:** o único RPC de invocação que o cliente manda ao servidor
  **não leva posição**. `ActivateCurrentOtomo(Transform)`, `ActivatePalByHandle` e
  `ActivateCurrentOtomoFromBallNative` são eventos de Blueprint que spawnam ator: só valem
  rodando no servidor. Chamados num cliente remoto, no melhor caso não fazem nada; no pior criam
  um ator local fora de sincronia (risco de crash/dessync). Por isso o mod **não** chama esses.

## 3. Como os mods atuais fazem
| Mod | Como | Multiplayer |
|---|---|---|
| **Better Pal Summoning (Throw Pal Sphere)**, CurseForge, ItsZiliya, out/2026, jogo 1.0.1, "All Rights Reserved" | Abordagem descrita pelo autor: equipa `ThrowOtomoPalWeapon` (`Shooter:AttachWeapon`), `Shooter:SetAiming(1,true)`, dispara com `Shooter:ChangeIsShooting_ToServer(id,true,false)` e solta 150 ms depois; a física e a invocação no impacto são do próprio jogo. Cliente sem autoridade também chama `AttachSpawnOtomoPalThrowWeapon_ToServer` para os outros verem a esfera. | Só no cliente; diz funcionar em servidor dedicado alheio. Recolher com `ReturnOtomoPalToHolder` foi **fonte de crash** em cliente sem autoridade (o autor desligou). Hook de aggro no `OnHit` também crashava com controlador inválido. |
| **Full Sphere Summon (FSS)**, Nexus 3620, jul/2026 | Lua UE4SS + PalSchema, com animação e efeitos | Página de terceiros diz "só single-player"; changelog citado fala em multiplayer. Não confirmado. |
| Alternative Pal Summon, Nexus 1942 | Só muda onde o Pal aparece, sem arremesso | — |

Todas as assinaturas usadas existem no ModdingKit: `AttachWeapon(APalWeaponBase*, bool)`,
`SetAiming(EPalShooterFlagContainerPriority, bool)`, `EndAim(bool)`,
`ChangeIsShooting_ToServer(int32, bool, bool)` (Server, Reliable), `TryEquipNowSelectedWeapon()`,
`AttachSpawnOtomoPalThrowWeapon_ToServer(int32, bool, bool)` (Server, Reliable).

**Atualização 2026-12-09 (patch do jogo do mesmo dia):** assinaturas lidas offline da reflexão do
`Palworld-Win64-Shipping.exe` (listas de `FPropertyParams` de cada UFunction), sem chamar o jogo. O disparo passou a ter 4 parâmetros:
`ChangeIsShooting_ToServer(id, isShooting, bCanShootOnRelease, bRequestedThrowObject)`, e
`ChangeIsShooting_ToALL` também. As demais não mudaram:
- `AttachWeapon(weapon, bSkipLocalControlCheck)`;
- `SetAiming(Priority, bIsAiming)`;
- `EndAim(bAllEndAim)`;
- `AttachSpawnOtomoPalThrowWeapon_ToServer(IssuerID, IsAttach, ShouldEquipDummyWeapon)`;
- `SetDisableThrowPalFlag(flagName, isDisable)`.

`TryEquipNowSelectedWeapon`, `ThrowOtomoPalWeapon`, `TryGetSpawnedOtomo`, `IsDeadSelectedOtomo` e
`CanAim` também existem no exe. O Better Pal Summoning ainda chama o disparo com 3 parâmetros, então
também quebra neste patch.

## 4. Respostas diretas
- **(a) Detectar onde a esfera cai:** acompanhar o ator `BP_ThrowPal_ThrowObject_C` (FindAllOf +
  `K2_GetActorLocation`) até ele sumir, e ler a posição do Pal com `TryGetSpawnedOtomo()`. Só leitura.
  Alternativa: hook em `BP_ThrowPal_ThrowObject_C:OnHit` (adiado: exige achar a classe carregada; o
  mod atual usa `StaticFindObject`, que o PWReader proíbe).
- **(b) Invocar no ponto:** não é preciso chamar a invocação. A arma de arremesso antiga, disparada
  pelo RPC normal de tiro, faz o servidor rodar a queda e invocar o Pal ali.
- **(c) Multiplayer:** o cliente manda RPCs que já existem no jogo (tiro, mira, anexar arma de
  arremesso); o servidor executa a física e a invocação. Não há RPC com posição forjada nem
  alteração de inventário. O que o servidor pode recusar: hoje nada conhecido (o mod público funciona
  como cliente em dedicado alheio). Pode recusar no futuro se a Pocketpair cortar a arma de arremesso
  no servidor, ou se o PalDefender validar "Pal invocado longe do jogador". Sem documentação pública
  do PalDefender sobre isso: **precisa de teste em cada servidor**.

## Fontes
- https://pocketpair.jp/en/news/regarding-the-lawsuit-changes-to-palworld-and-the-future/
- https://80.lv/articles/ball-throwing-pal-summoning-mechanics-in-palworld-changed/
- https://gameworldobserver.com/2024/12/10/palworld-summoning-mechanic-changes-nintendo-lawsuit
- https://www.curseforge.com/palworld/lua-code-mods/better-pal-summoning-throw-pal-shere
- https://www.nexusmods.com/palworld/mods/3620 (FSS) e https://vgtimes.com/games/palworld/files/96154-.html
- https://steamcommunity.com/app/1623730/discussions/0/592888815005206694
- https://github.com/localcc/PalworldModdingKit (headers `PalOtomoHolderComponentBase.h`,
  `PalLoadoutSelectorComponent.h`, `PalShooterComponent.h`, `PalPlayerController.h`, `PalUtility.h`)
- https://github.com/Ultimeit/PalDefender
