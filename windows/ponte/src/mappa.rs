//! La mappa sotto una corsa registrata: un riquadro alla volta da OpenFreeMap (dati OpenStreetMap), solo se la persona l'ha accesa.
//! Lo si controlla anche qui, non solo nella pagina. Ciò che esce è la zona guardata, a riquadri; niente va sul disco: i riquadri salvati direbbero dove si corre.

use crate::rete::{self, Guasto};
use base64::Engine;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::sync::Mutex;
use std::time::{Duration, Instant};

/// L'elenco del fornitore: dice dove stanno i riquadri della settimana.
const ELENCO: &str = "https://tiles.openfreemap.org/planet";
const CASA: &str = "https://tiles.openfreemap.org/";
const GIORNO: Duration = Duration::from_secs(24 * 3600);

#[derive(Default)]
struct Memoria {
    modello: Option<(String, Instant)>,
    riquadri: HashMap<(u32, u32, u32), Vec<u8>>,
}
static MEMORIA: Mutex<Option<Memoria>> = Mutex::new(None);
fn memoria<T>(fai: impl FnOnce(&mut Memoria) -> T) -> T {
    fai(MEMORIA.lock().unwrap_or_else(|e| e.into_inner()).get_or_insert_default())
}

/// `mappa.riquadro {z, x, y}` → `{dati}` in base64; vuoto dove non c'è niente da disegnare.
pub fn call(cmd: &str, a: &Value) -> Result<Value, (String, String)> {
    let no = |c: &str| (c.to_string(), "La mappa non si carica.".to_string());
    if !wellcraft_core::call("training.run.map.get", &json!({})).is_ok_and(|v| v["enabled"] == true) {
        memoria(|m| *m = Memoria::default());
        return Err(no("spento"));
    }
    let n = |k: &str| a[k].as_u64().and_then(|v| u32::try_from(v).ok());
    let (Some(z), Some(x), Some(y)) = (n("z"), n("x"), n("y")) else { return Err(no("arg")) };
    if cmd != "mappa.riquadro" || z > 14 || x >= 1 << z || y >= 1 << z {
        return Err(no("arg"));
    }
    let b = riquadro(z, x, y).map_err(|e| no(if e == Guasto::SenzaRete { "rete" } else { "inatteso" }))?;
    Ok(json!({ "dati": base64::engine::general_purpose::STANDARD.encode(b) }))
}

fn riquadro(z: u32, x: u32, y: u32) -> Result<Vec<u8>, Guasto> {
    if let Some(b) = memoria(|m| m.riquadri.get(&(z, x, y)).cloned()) {
        return Ok(b);
    }
    let nota = memoria(|m| m.modello.clone()).filter(|(_, quando)| quando.elapsed() < GIORNO).map(|(t, _)| t);
    let modello = match nota {
        Some(t) => t,
        None => {
            let t = modello(&rete::prendi(ELENCO, Duration::from_secs(10), 1 << 20)?).ok_or(Guasto::Illeggibile)?;
            memoria(|m| m.modello = Some((t.clone(), Instant::now())));
            t
        }
    };
    let url = modello.replace("{z}", &z.to_string()).replace("{x}", &x.to_string()).replace("{y}", &y.to_string());
    let b = match rete::prendi(&url, Duration::from_secs(15), 4 << 20) {
        Ok(b) => b,
        Err(Guasto::Risposta(204 | 404)) => Vec::new(),
        Err(e) => return Err(e),
    };
    memoria(|m| {
        if m.riquadri.len() >= 96 {
            m.riquadri.clear();
        }
        m.riquadri.insert((z, x, y), b.clone());
    });
    Ok(b)
}

/// L'indirizzo dei riquadri, solo se resta in casa del fornitore.
fn modello(elenco: &[u8]) -> Option<String> {
    let v: Value = serde_json::from_slice(elenco).ok()?;
    let t = v["tiles"][0].as_str()?;
    (t.starts_with(CASA) && ["{z}", "{x}", "{y}"].iter().all(|k| t.contains(k))).then(|| t.to_string())
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    #[test]
    fn the_tiles_stay_at_the_same_provider() {
        let m = |t: &str| modello(json!({ "tiles": [t] }).to_string().as_bytes());
        assert!(m("https://tiles.openfreemap.org/planet/20261227_pt/{z}/{x}/{y}.pbf").is_some());
        for t in ["https://altrove.example/{z}/{x}/{y}", "http://tiles.openfreemap.org/{z}/{x}/{y}", "https://tiles.openfreemap.org/fisso"] {
            assert_eq!(m(t), None, "{t}");
        }
    }

    /// Dentro l'unico test che apre l'archivio (`lib.rs`).
    pub fn nothing_leaves_when_the_map_is_off() {
        let c = |a: Value| crate::call("mappa.riquadro", a)["error"]["code"].clone();
        assert_eq!(c(json!({ "z": 14, "x": 1, "y": 1 })), "spento");
        crate::call("training.run.map.set", json!({ "enabled": true }));
        for a in [json!({}), json!({ "z": 15, "x": 0, "y": 0 }), json!({ "z": 2, "x": 4, "y": 0 }), json!({ "z": 2, "x": -1, "y": 0 })] {
            assert_eq!(c(a), "arg");
        }
        crate::call("training.run.map.set", json!({ "enabled": false }));
    }

    /// Va in rete: `cargo test -p wellcraft-ponte -- --ignored mappa_vera`. Un riquadro del Colosseo.
    #[test]
    #[ignore]
    fn mappa_vera() {
        assert!(riquadro(14, 8760, 6089).unwrap().len() > 1000);
    }
}
