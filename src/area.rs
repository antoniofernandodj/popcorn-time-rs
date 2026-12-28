//! O espaço das barras do Android e do teclado.
//!
//! A tag `safearea` do Glacier (0.197) mede uma vez só, ao ler a tela, antes de
//! a janela existir, e fica em zero. Até o motor corrigir, o script pergunta
//! aqui a cada segundo e grava o valor em `ctx.recuo`.

use glacier_ui::safearea::{Insets, current};

/// Um `padding`: cima, direita, baixo e esquerda. Vazio enquanto o Android não
/// informou a área útil. Fora dele é sempre zero.
pub fn recuo() -> String {
    formatar(current())
}

/// Sem a área útil, o Glacier dá a janela inteira como recuo da direita e de
/// baixo. Com ela, o alto nunca é zero: é a barra de notificações.
fn formatar(i: Insets) -> String {
    if i.top == 0.0 && i.left == 0.0 && i.right > 0.0 && i.bottom > 0.0 {
        return String::new();
    }
    i.padding([true; 4])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn as_barras_viram_padding() {
        let em_pe = Insets {
            top: 24.0,
            bottom: 48.0,
            ..Insets::ZERO
        };
        assert_eq!(formatar(em_pe), "24 0 48 0");
        assert_eq!(formatar(Insets::ZERO), "0 0 0 0");
    }

    #[test]
    fn a_janela_inteira_nao_e_recuo() {
        let cedo = Insets {
            right: 360.0,
            bottom: 740.0,
            ..Insets::ZERO
        };
        assert_eq!(formatar(cedo), "");
    }
}
