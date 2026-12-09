# Known issues / Problemas conhecidos

## 1. A sphere is drawn in the hand at the end of the throw animation
**Status:** known, not fixed yet (v0.8.0). Tracked in / Acompanhado em:
[issue #1](https://github.com/DavyMassoneto/PalThrowSummon/issues/1).

**EN:** At the end of the throw animation, while the sphere is still flying, the character pulls a sphere
into the hand instead of going back to the previous weapon (for example, the sword). The throw itself and
the Pal summon work normally; the sphere in the hand goes away when the Pal appears.

**PT-BR:** Ao fim da animação de arremesso, o personagem ainda puxa uma esfera na mão (em vez de voltar à
arma anterior, como a espada) enquanto a esfera voa; o lançamento e a invocação do Pal funcionam
normalmente. A esfera na mão some quando o Pal aparece.

## 2. Design risks / Riscos do desenho
- **Server may refuse / O servidor pode recusar.** The mod only uses the game's own throw weapon and
  shooting calls, but a server or an anti-cheat such as PalDefender may block or flag the throw or a Pal
  summoned away from the player. Tested only on one friends' server.
  / O mod só usa a arma de arremesso e as chamadas de tiro do próprio jogo, mas um servidor ou um
  anti-cheat como o PalDefender pode bloquear ou acusar o arremesso ou um Pal invocado longe do jogador.
  Testado só em um servidor de amigos.
- **Game patches / Patches do jogo.** Function names and parameters change with game patches (the patch of
  2026-12-09 added a 4th parameter to the shooting call). A new patch can break the mod until it is updated.
  / Nomes de funções e parâmetros mudam com patches (o patch de 2026-12-09 acrescentou um 4º parâmetro à
  chamada de tiro). Um patch novo pode quebrar o mod até ele ser atualizado.
- **Vanilla summon / Invocação normal.** While the mod is on and no Pal is out, it disables the game's
  "summon next to the player" with the game's own flag, so E does not summon twice. If a future patch adds
  another path for E, a double summon could happen.
  / Com o mod ligado e nenhum Pal fora, ele desliga a invocação "ao lado do jogador" com a bandeira do
  próprio jogo, para o E não invocar duas vezes. Se um patch criar outro caminho para o E, pode haver
  invocação dupla.
