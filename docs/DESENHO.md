# Desenho do mod PalThrowSummon (v0.8.0)

## O que faz
O jogador segura **E** (a tecla de invocar Pal do jogo), mira e solta: a esfera do Pal selecionado
no time é arremessada e o Pal aparece onde ela cai. **F3** desliga/religa o mod em jogo. É o
jogador que aperta a tecla; o mod não envia teclas nem lê a tela.

O mod não reimplementa física nem invocação. O jogo ainda tem a arma de arremesso de Pal
(`LoadoutSelectorComponent.ThrowOtomoPalWeapon`) e o projétil `BP_ThrowPal_ThrowObject_C`; o mod
só equipa essa arma, mira, dispara pelo caminho normal de tiro do jogo e devolve a arma anterior.
A queda e a invocação no ponto de impacto são do próprio jogo, no servidor.

## Fluxo (máquina de estados, só memória)
```
boot --start_delay--> wait --jogador válido por settle_seconds, sem LoadMap por loadmap_quiet_seconds--> ready
ready (ligado, sem Pal fora) --> SetDisableThrowPalFlag(true): o E deixa de invocar "ao lado"
ready (desligado ou com Pal fora) --> SetDisableThrowPalFlag(false): o E volta ao jogo
ready --E--> [game thread] confere: sem Pal fora, Pal não desmaiado, ThrowOtomoPalWeapon válido, CanAim()
      --ok--> AttachWeapon(ThrowOtomoPalWeapon) [+ AttachSpawnOtomoPalThrowWeapon_ToServer se cliente]
              SetAiming --> aiming
aiming --E solto--> EndAim; tentativa 1 "jogo" (ShooterComponent.PullTrigger/ReleaseTrigger)
                    reserva "rpc_true" só se a 1ª não fizer nem esfera nem Pal em ball_wait_ms
firing --> fim da montagem de arremesso com esfera nova no ar --> TryEquipNowSelectedWeapon
           (se a montagem não for legível: devolve a arma quando o Pal aparece)
tracking (só leitura) --> "resultado" no log --> cooldown --> ready
qualquer fase --LoadMapPre--> wait (aborta, nenhuma chamada)
passo falha --> limpeza (solta o tiro, encerra a mira, devolve a arma) --> ready
```

## Segurança contra crash
- Callback da tecla e gancho `LoadMapPre` só mudam bandeiras; todo acesso ao engine é em
  `ExecuteInGameThread`, dentro de `pcall`, um job por vez.
- Nenhum UObject guardado entre ticks: controlador, personagem e componentes são buscados de novo e
  conferidos com `IsValid` a cada job. Controlador escolhido por `IsLocalController()`.
- Passo escrito no log antes de cada chamada que muda estado; a última linha aponta o culpado.
- Proibido no código (teste automático): `StaticFindObject`, `RegisterHook`, `os.execute`,
  `io.popen`, `io.open`, `setlocale`, `ReturnOtomoPalToHolder`, `ChallengeCapture`,
  `ActivateCurrentOtomo*`, `ActivatePalByHandle`, aggro/`ChangeHate`.
- O mod não grava arquivo. Só escreve no UE4SS.log, com teto fixo por sessão (`max_log_bytes`).

## Cliente x servidor
| Peça | Onde | Precisa? |
|---|---|---|
| UE4SS + `PalThrowSummon` | PC de quem quer arremessar | **Sim**. |
| Outros jogadores | PCs deles | Não: veem a esfera e o Pal pela replicação normal. |
| Servidor | — | Nada na versão atual: a física da esfera e a invocação no impacto já rodam no servidor pelo código do próprio jogo. |
| PalDefender ou outro anti-cheat | Servidor | Pode recusar ou acusar o arremesso. Não verificado. |

## Detalhes descobertos (notas curtas)
- Patch de 2026-12-09: `ChangeIsShooting_ToServer` passou a ter 4 parâmetros
  (`id, isShooting, bCanShootOnRelease, bRequestedThrowObject`). Com `bRequestedThrowObject=false`
  e a arma de arremesso na mão, o disparo é descartado em silêncio.
- O `id` do disparo é o `PlayerId` do jogador (do `PlayerState`), não um contador: com outro valor,
  o eco do servidor faz o cliente arremessar de novo (segunda esfera).
- Esferas de arremessos anteriores ficam paradas no mundo; o mod anota as que já existem antes do E e
  conta só as novas.

## Incertezas
- Nomes de funções e parâmetros mudam com patches do jogo; um patch pode quebrar o mod.
- Não se sabe se todo servidor/PalDefender aceita a invocação longe do jogador.
- Bug conhecido: ver [KNOWN_ISSUES.md](../KNOWN_ISSUES.md).
