//! Le figure degli esercizi (`apple/App/figure.bin`, lette come in `apple/App/FigureStore.swift`).
//! Formato: «WCF1», lunghezza dell'indice (u32), indice JSON, poi i disegni compressi in LZFSE.
//! Qui si legge soltanto: un esercizio ha una figura solo se quella figura mostra proprio lui.

use serde_json::{json, Map, Value};
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::Path;
use std::sync::{Mutex, OnceLock};

struct Store {
    file: Mutex<File>,
    base: u64,
    figures: Vec<Value>,
    names: Map<String, Value>,
}

static STORE: OnceLock<Option<Store>> = OnceLock::new();

/// Senza il file, o con un file rovinato, le figure non ci sono: la pagina mostra altro e il resto dell'app funziona.
pub fn start(path: &Path) {
    STORE.get_or_init(|| load(path));
}

fn load(path: &Path) -> Option<Store> {
    let mut file = File::open(path).ok()?;
    let size = file.metadata().ok()?.len();
    let mut head = [0u8; 8];
    file.read_exact(&mut head).ok()?;
    let len = u32::from_le_bytes(head[4..8].try_into().ok()?) as u64;
    if &head[..4] != b"WCF1" || 8 + len > size {
        return None;
    }
    let mut index = vec![0; len as usize];
    file.read_exact(&mut index).ok()?;
    let mut index: Value = serde_json::from_slice(&index).ok()?;
    let figures = index["figures"].as_array()?.clone();
    let names = index["names"].as_object_mut().map(std::mem::take)?;
    Some(Store { file: Mutex::new(file), base: 8 + len, figures, names })
}

/// `{nome}` oppure `{id}`; `vista`: lato, fronte, retro; `tutti`: ogni fotogramma, altrimenti solo la posa ferma.
/// Risponde nullo se quell'esercizio non ha una figura propria.
pub fn read(args: &Value) -> Value {
    let Some(Some(s)) = STORE.get() else { return Value::Null };
    s.read(args).unwrap_or(Value::Null)
}

impl Store {
    fn by_id(&self, id: &str) -> Option<usize> {
        self.figures.iter().rposition(|f| f["id"] == id)
    }

    fn read(&self, args: &Value) -> Option<Value> {
        let main = match (args["nome"].as_str(), args["id"].as_str()) {
            (Some(n), _) => self.names.get(&norm(n))?.as_u64()? as usize,
            (_, Some(id)) => self.by_id(id)?,
            _ => return None,
        };
        let id = self.figures.get(main)?["id"].as_str()?;
        let view = |v: &str| self.by_id(&format!("{id}@{v}"));
        let views: Vec<_> = ["lato", "fronte", "retro"].into_iter().filter(|v| view(v).is_some()).collect();
        let info = &self.figures[args["vista"].as_str().and_then(view).unwrap_or(main)];
        let frames = info["frames"].as_u64()? as usize;
        let rest = (info["rest"].as_u64()? as usize).min(frames.saturating_sub(1));
        let raw = self.raw(info)?;
        let all = args["tutti"] == true;
        let drawn = if all { 0..frames } else { rest..rest + 1 };
        let drawings: Option<Vec<_>> = drawn.map(|f| frame(&raw, f)).collect();
        Some(json!({
            "id": info["id"], "larga": info["width"], "alta": info["height"], "fotogrammi": frames, "riposo": rest,
            "ciclo": info["loop"], "sola_andata": info["oneWay"], "tenuta": info["hold"], "sinistra": info["left"],
            "secondi": info["seconds"], "viste": views, "disegni": drawings?,
        }))
    }

    fn raw(&self, info: &Value) -> Option<Vec<u8>> {
        let mut packed = vec![0; info["bytes"].as_u64()?.min(16 << 20) as usize];
        {
            let mut f = self.file.lock().ok()?;
            f.seek(SeekFrom::Start(self.base + info["offset"].as_u64()?)).ok()?;
            f.read_exact(&mut packed).ok()?;
        }
        let mut raw = Vec::new();
        lzfse_rust::decode_bytes(&packed, &mut raw).ok()?;
        Some(raw)
    }
}

/// Un fotogramma: per ogni area il suo tracciato, scritto come i percorsi SVG.
fn frame(raw: &[u8], n: usize) -> Option<Value> {
    let at = raw.get(n * 4..n * 4 + 4)?;
    let mut r = Reader { raw, at: u32::from_le_bytes(at.try_into().ok()?) as usize };
    let mut paths: Map<String, Value> = Map::new();
    let mut texts: std::collections::BTreeMap<i64, String> = Default::default();
    for _ in 0..r.varint()? {
        let (head, count) = (r.varint()?, r.varint()?);
        let (mut x, mut y) = (r.varint()?, r.varint()?);
        let d = texts.entry(head >> 1).or_default();
        d.push_str(&format!("M{x} {y}"));
        for i in 1..count.max(1) {
            x += r.delta()?;
            y += r.delta()?;
            d.push_str(&format!("{}{x} {y}", if i == 1 { "L" } else { " " }));
        }
        if head & 1 == 1 {
            d.push('Z');
        }
    }
    for (k, d) in texts {
        paths.insert(k.to_string(), d.into());
    }
    Some(paths.into())
}

struct Reader<'a> {
    raw: &'a [u8],
    at: usize,
}

impl Reader<'_> {
    fn varint(&mut self) -> Option<i64> {
        let (mut v, mut shift) = (0i64, 0);
        loop {
            let b = *self.raw.get(self.at)? as i64;
            self.at += 1;
            v |= (b & 127) << shift;
            shift += 7;
            if b < 128 {
                return Some(v);
            }
            if shift > 35 {
                return None;
            }
        }
    }
    fn delta(&mut self) -> Option<i64> {
        let v = self.varint()?;
        Some((v >> 1) ^ -(v & 1))
    }
}

/// Senza maiuscole né accenti, come le chiavi dell'indice.
fn norm(s: &str) -> String {
    s.to_lowercase()
        .chars()
        .filter(|c| !('\u{300}'..='\u{36f}').contains(c))
        .map(|c| match c {
            'à' | 'á' | 'â' | 'ä' | 'ã' => 'a',
            'è' | 'é' | 'ê' | 'ë' => 'e',
            'ì' | 'í' | 'î' | 'ï' => 'i',
            'ò' | 'ó' | 'ô' | 'ö' | 'õ' => 'o',
            'ù' | 'ú' | 'û' | 'ü' => 'u',
            'ç' => 'c',
            'ñ' => 'n',
            '’' => '\'',
            c => c,
        })
        .collect::<String>()
        .trim()
        .to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_name_opens_a_figure_and_every_figure_decodes() {
        let s = load(&Path::new(env!("CARGO_MANIFEST_DIR")).join("../../apple/App/figure.bin")).expect("figure.bin");
        assert!(s.figures.len() > 100);
        for (name, i) in &s.names {
            assert_eq!(&norm(name), name, "chiave non normalizzata");
            assert!((i.as_u64().unwrap() as usize) < s.figures.len());
        }
        for f in &s.figures {
            let r = s.read(&json!({ "id": f["id"], "tutti": true })).unwrap_or_else(|| panic!("figura illeggibile: {}", f["id"]));
            assert_eq!(r["disegni"].as_array().unwrap().len() as u64, f["frames"].as_u64().unwrap());
        }
        let bench = s.read(&json!({ "nome": "  Panca Piana " })).expect("panca piana");
        assert!(bench["disegni"][0]["0"].as_str().unwrap().starts_with('M'));
        assert!(s.read(&json!({ "nome": "esercizio che non esiste" })).is_none());
    }
}
