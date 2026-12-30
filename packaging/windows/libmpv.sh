#!/bin/sh
# Põe a libmpv do Windows numa pasta: a DLL, as licenças e a versão.
#
#     packaging/windows/libmpv.sh PASTA
#
# Baixa a compilação LGPL mais nova (a comum é GPL, e imporia a licença ao app).
# A versão não é fixa de propósito: cada release sai com a libmpv do dia, com as
# correções de segurança, e o projeto que a compila só guarda 30 dias.
#
# `LIBMPV_DLL=caminho` usa uma DLL sua, sem rede.
set -eu

DESTINO=${1:?uso: libmpv.sh PASTA}
AQUI=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ORIGEM=${LIBMPV_ORIGEM:-https://github.com/zhongfly/mpv-winbuild}

erro() {
    echo "ERRO: $*" >&2
    exit 1
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

baixar() {
    curl -fsSL --retry 3 -o "$TMP/$2" "$1" || erro "não baixei $1"
}

extrair() {
    for programa in 7z 7zz 7za; do
        if command -v "$programa" >/dev/null 2>&1; then
            "$programa" x -y -o"$TMP/pacote" "$1" >/dev/null && return
        fi
    done
    # O `tar` do Windows também é um bsdtar; os antigos não leem 7z.
    for programa in bsdtar /c/Windows/System32/tar.exe; do
        if command -v "$programa" >/dev/null 2>&1; then
            (cd "$TMP/pacote" && "$programa" -xf "../$(basename "$1")") && return
        fi
    done
    erro "não abri o pacote: instale o 7-Zip (no Debian, p7zip-full)"
}

if [ -n "${LIBMPV_DLL:-}" ]; then
    [ -f "$LIBMPV_DLL" ] || erro "LIBMPV_DLL não existe: $LIBMPV_DLL"
    DLL=$LIBMPV_DLL
    VERSAO="fornecida por quem montou o pacote"
else
    # A `latest` redireciona para a página da versão, que termina na tag.
    PAGINA=$(curl -fsS -o /dev/null -w '%{redirect_url}' "$ORIGEM/releases/latest") ||
        erro "não consultei $ORIGEM"
    TAG=${PAGINA##*/tag/}
    [ -n "$TAG" ] && [ "$TAG" != "$PAGINA" ] || erro "não achei a versão mais nova"

    baixar "$ORIGEM/releases/download/$TAG/sha256.txt" somas.txt
    # O `-v3-` só roda em processadores de 2013 em diante.
    NOME=$(grep -oE 'mpv-dev-lgpl-x86_64-[0-9]{8}-git-[0-9a-f]+\.7z' \
        "$TMP/somas.txt" | head -n 1) || true
    [ -n "$NOME" ] || erro "a versão $TAG não tem a compilação LGPL"
    SOMA=$(grep -F "$NOME" "$TMP/somas.txt" | grep -oiE '[0-9a-f]{64}' |
        head -n 1 | tr 'A-F' 'a-f') || true
    [ -n "$SOMA" ] || erro "o sha256.txt não traz a soma de $NOME"

    echo "Baixando $NOME..."
    baixar "$ORIGEM/releases/download/$TAG/$NOME" "$NOME"
    OBTIDA=$(sha256sum "$TMP/$NOME" | cut -d' ' -f1)
    [ "$OBTIDA" = "$SOMA" ] || erro "$NOME chegou corrompido (soma $OBTIDA)"

    mkdir "$TMP/pacote"
    extrair "$TMP/$NOME"
    DLL=$(find "$TMP/pacote" -name libmpv-2.dll -type f | head -n 1)
    [ -n "$DLL" ] || erro "$NOME não traz a libmpv-2.dll"
    VERSAO=$NOME
fi

mkdir -p "$DESTINO/licencas"
cp "$DLL" "$DESTINO/libmpv-2.dll"
# CRLF, para o Bloco de Notas antigo.
for texto in "$AQUI"/licencas/*.txt; do
    sed 's/\r*$/\r/' "$texto" >"$DESTINO/licencas/$(basename "$texto")"
done
printf '%s\r\n' "$VERSAO" >"$DESTINO/licencas/VERSAO.txt"
echo "  libmpv: $VERSAO"
