-- Configuracao do PalThrowSummon. Apague uma linha para usar o padrao.
-- Somente ASCII neste arquivo (o UE4SS le com a codepage do sistema).
return {
    mode = "ativo",              -- ao abrir o jogo: "ativo" arremessa | "seco" so registra
    key = "E",                   -- tecla de arremesso que o JOGADOR aperta (o mod nao envia teclas)
                                 -- E = invocar Pal no jogo; o mod so age com a esfera do Pal disponivel
    toggle_key = "F3",           -- desliga/religa em jogo (so com o mod parado; nao e salvo)
    hold_to_aim = true,          -- segura E = mira, solta = lanca (toque rapido = lanca reto)
    suppress_vanilla_summon = true, -- ligado e sem Pal fora: E deixa de invocar ao lado e arremessa
    start_delay_seconds = 10,    -- nada de engine antes disso (tela de titulo)
    settle_seconds = 3,          -- jogador valido e mesmo mundo ha pelo menos isso
    loadmap_quiet_seconds = 8,   -- e nenhum carregamento de mapa ha pelo menos isso
    cooldown_ms = 2000,          -- intervalo minimo entre arremessos
    aim_timeout_ms = 8000,       -- mirando ha mais que isso sem soltar = cancela
    ball_wait_ms = 2500,         -- sem Pal ate aqui depois de soltar = disparo falhou
    empty_retries = 0,           -- esfera saiu e nenhum Pal: nao refaz (refazer gera segunda esfera)
    max_shots = 4,               -- teto de disparos num mesmo E
    giveback_ms = 5000,          -- E recusado (ex.: jogo nao deixa mirar): E volta ao jogo por esse tempo
    variants = "jogo,rpc_true",  -- tentativas em ordem; a 2a so se a 1a nao fizer esfera nem Pal:
                                 -- rpc_true / rpc_false = ChangeIsShooting_ToServer(bRequestedThrowObject)
                                 -- jogo = PullTrigger/ReleaseTrigger (o clique do jogo)
    auto_off_after = 2,          -- E seguidos sem esfera ate o mod se desligar sozinho (0 = nunca)
    track_ms = 6000,             -- acompanha a esfera por ate isso depois do arremesso (so leitura)
    max_log_lines = 400,         -- teto de linhas no UE4SS.log por sessao
    max_log_bytes = 10000,       -- teto de bytes no UE4SS.log por sessao
}
