#!/bin/sh
# Instalado como /usr/bin/popcorn-time-rs pelo .deb.
#
# O programa de verdade fica em /usr/share/popcorn-time-rs/, junto do views/,
# porque o app resolve os templates contra o DIRETÓRIO DE TRABALHO — é o que dá
# o hot-reload em dev. Sem este `cd`, rodar `popcorn-time-rs` de qualquer pasta
# abriria uma janela vazia, sem mensagem de erro nenhuma.
cd /usr/share/popcorn-time-rs || exit 1
exec ./popcorn-time-rs "$@"
