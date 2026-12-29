//! Os downloads com o app em segundo plano, no Android.
//!
//! Lá o sistema congela quem sai da tela. O `ServicoDeFundo`, em Kotlin, evita
//! isso, e daqui sai quando ele é preciso: a tela não serve, porque para junto.

use serde_json::Value;

#[cfg(target_os = "android")]
const INTERVALO: std::time::Duration = std::time::Duration::from_secs(2);

/// O que a notificação mostra.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Andamento {
    /// Zero: nada baixando, e o app pode ser congelado.
    quantos: usize,
    /// A média dos que estão baixando.
    porcento: u8,
    /// Só quando é um.
    nome: String,
}

/// `itens` é a lista do Seedbox. Conferir os arquivos não começa nada, porque
/// ao abrir o app isso acontece até com os prontos; mas um download que está
/// conferindo continua.
fn andamento(itens: &[Value], baixava: bool) -> Andamento {
    let ativos: Vec<_> = itens
        .iter()
        .filter(|i| match i["state"].as_str().unwrap_or_default() {
            "baixando" | "buscando metadados" | "na fila" => true,
            "verificando arquivos" => baixava,
            _ => false,
        })
        .collect();
    let soma: f64 = ativos.iter().filter_map(|i| i["progress"].as_f64()).sum();
    let nome = match ativos[..] {
        [um] => um["name"].as_str().unwrap_or_default().to_string(),
        _ => String::new(),
    };
    Andamento {
        quantos: ativos.len(),
        porcento: (soma / ativos.len().max(1) as f64) as u8,
        nome,
    }
}

/// Acompanha os downloads enquanto o processo existir.
#[cfg(target_os = "android")]
pub fn vigiar() {
    static UMA_VEZ: std::sync::Once = std::sync::Once::new();
    UMA_VEZ.call_once(|| {
        crate::torrents::runtime().spawn(async {
            let mut ultimo = Andamento::default();
            loop {
                tokio::time::sleep(INTERVALO).await;
                // Também anda a fila de torrents, que a tela não anda mais.
                let lista = crate::torrents::listar();
                let lista: Value =
                    serde_json::from_str(&lista).unwrap_or_default();
                let itens = lista["items"].as_array().cloned();
                let novo =
                    andamento(&itens.unwrap_or_default(), ultimo.quantos > 0);
                if novo == ultimo {
                    continue;
                }
                match avisar(&novo) {
                    Ok(()) => ultimo = novo,
                    Err(e) => log::warn!("serviço de fundo: {e}"),
                }
            }
        });
    });
}

/// `MainActivity.baixando(quantos, porcento, nome)`.
#[cfg(target_os = "android")]
fn avisar(a: &Andamento) -> jni::errors::Result<()> {
    use jni::{JValue, jni_sig, jni_str};

    crate::tela::na_tela(|env, tela| {
        let nome = env.new_string(&a.nome)?;
        env.call_method(
            tela,
            jni_str!("baixando"),
            jni_sig!("(IILjava/lang/String;)V"),
            &[
                JValue::Int(a.quantos as i32),
                JValue::Int(a.porcento.into()),
                JValue::from(&nome),
            ],
        )?;
        Ok(())
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn item(nome: &str, estado: &str, progresso: f64) -> Value {
        json!({ "name": nome, "state": estado, "progress": progresso })
    }

    #[test]
    fn so_o_que_baixa_segura_o_app() {
        let parados = [
            item("a", "compartilhando", 100.0),
            item("b", "concluído", 100.0),
            item("c", "pausado", 40.0),
            item("d", "erro", 10.0),
        ];
        assert_eq!(andamento(&parados, true), Andamento::default());

        let um = [item("a", "pausado", 9.0), item("b", "baixando", 41.7)];
        let esperado = Andamento {
            quantos: 1,
            porcento: 41,
            nome: "b".into(),
        };
        assert_eq!(andamento(&um, false), esperado);

        let dois = [
            item("a", "buscando metadados", 0.0),
            item("b", "baixando", 50.0),
        ];
        let a = andamento(&dois, false);
        assert_eq!((a.quantos, a.porcento, a.nome.as_str()), (2, 25, ""));
    }

    #[test]
    fn conferir_nao_comeca_mas_continua() {
        let itens = [item("a", "verificando arquivos", 0.0)];
        assert_eq!(andamento(&itens, false).quantos, 0);
        assert_eq!(andamento(&itens, true).quantos, 1);
    }
}
