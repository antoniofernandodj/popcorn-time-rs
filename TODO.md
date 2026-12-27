# TODO

O que está implementado, mas ainda não foi conferido no app aberto.

## Backup

Configurações → Banco de Dados (`views/scripts/handlers/ajustes.luau`). O teste
automático cobre só as configurações: o que sai, o que entra e os segredos de
fora.

- [ ] Exportar: o diálogo salva o JSON, sem senhas, chaves nem a conta do
      Jellyfin.
- [ ] Importar o mesmo arquivo com o app zerado: voltam configurações,
      favoritos, assistidos, histórico e coleção, sem reiniciar.
- [ ] Importar um arquivo que não é do app avisa e não muda nada.
- [ ] Cancelar o diálogo ou a confirmação não muda nada.

## Atalhos de teclado

Declarados em `views/app.gv` e listados em `views/atalhos.gv`.

- [ ] `Ctrl+1` a `Ctrl+6` trocam de aba.
- [ ] `Ctrl+F` abre a busca; `Ctrl+D`, `Ctrl+T` e `Ctrl+,` abrem Seedbox,
      Coleção e Configurações.
- [ ] `Esc` fecha um nível por vez: painel, ficha, busca.
- [ ] `Ctrl+P` pausa e continua o vídeo no VLC.
- [ ] Nenhum deles atrapalha a digitação com o foco num campo de texto.

## Bandeja

"Minimizar para a bandeja" (`src/main.rs`); vale a partir da próxima abertura.

- [ ] O ícone aparece, inclusive no KDE com Wayland.
- [ ] Fechar ou minimizar a janela mantém o app e os downloads rodando.
- [ ] "Abrir" traz a janela de volta; "Sair" encerra o app.
- [ ] Traduzir "Abrir" e "Sair": estão fixos em português no Rust.
