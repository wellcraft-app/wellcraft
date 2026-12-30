//! I permessi della tua IA: per ciascuna area leggere, aggiungere e modificare, eliminare. Li dà la persona
//! nell'app; qui si leggono a ogni chiamata, quindi spegnerne uno ha effetto subito. Nessuno strumento li può cambiare.
//!
//! `mcp.allow.<area>` apre la lettura; `mcp.allow.<area>.write` e `.delete` valgono solo se la lettura è aperta.
//! Salute e Diario chiedono anche il consenso dato nell'app; pasti e allenamenti, sul server, il loro.

use crate::tools::{Area, Tool};
use crate::BODY;
use serde_json::json;
use wellcraft_core::sync::undo;
use wellcraft_core::{dispatch, privacy, sync, Connection, CoreError, CoreResult};

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Op {
    Read,
    Write,
    Delete,
}

pub const AREAS: &[(&str, &str)] = &[("training", "Allenamento"), ("nutrition", "Nutrizione"), ("health", "Salute"), ("mind", "Diario")];

/// L'interruttore di un permesso.
pub fn key(area: &str, op: Op) -> String {
    match op {
        Op::Read => format!("mcp.allow.{area}"),
        Op::Write => format!("mcp.allow.{area}.write"),
        Op::Delete => format!("mcp.allow.{area}.delete"),
    }
}

fn on(conn: &Connection, key: &str) -> CoreResult<bool> {
    Ok(dispatch(conn, "settings.get", &json!({ "key": key }))?["value"] == "true")
}

pub fn enabled(conn: &Connection) -> CoreResult<bool> {
    on(conn, "mcp.enabled")
}

/// Perché l'IA non può farlo, o niente se può.
pub fn refusal(conn: &Connection, area: &str, op: Op) -> CoreResult<Option<String>> {
    let title = AREAS.iter().find(|a| a.0 == area).map_or(area, |a| a.1);
    let here = |what: String| Ok(Some(format!("{what} In WellCraft: Impostazioni → La tua IA.")));
    let consent = |what: &str| Ok(Some(format!("Manca il permesso perché la tua IA {what}. In WellCraft: Impostazioni → Privacy (sull’iPhone «Permessi e informativa»).")));
    if !on(conn, &key(area, Op::Read))? {
        return here(format!("La categoria «{title}» non è consentita."));
    }
    let private = matches!(area, "health" | "mind");
    // Un archivio che scarta Salute in arrivo non deve nemmeno scriverla: le sue scritture ignorerebbero quelle altrui.
    let dropped = if area == "mind" { sync::receives_without_journal(conn)? } else { sync::receives_without_health(conn)? };
    if private && dropped {
        return here(format!("La categoria «{title}» non è consentita."));
    }
    let (reads, writes) = if area == "mind" { ("mind_read", "mind_write") } else { ("ai_read", "ai_write") };
    if private && !privacy::active(conn, reads)? {
        return consent(if area == "mind" { "legga il Diario" } else { "legga Salute" });
    }
    if op != Op::Read && !on(conn, &key(area, op))? {
        return here(format!("{} non è consentito in «{title}».", if op == Op::Write { "Modificare i dati" } else { "Eliminare i dati" }));
    }
    if private && op != Op::Read && !privacy::active(conn, writes)? {
        return consent(if area == "mind" { "scriva nel Diario" } else { "scriva in Salute" });
    }
    if !private {
        let (read, write) = privacy::daily_allowed(conn)?;
        if !read || op != Op::Read && !write {
            return Ok(Some("Per usare pasti e allenamenti con la tua IA, accendi la voce in WellCraft: Impostazioni → Privacy (sull’iPhone «Permessi e informativa») → Pasti e allenamenti sugli altri tuoi dispositivi.".into()));
        }
    }
    Ok(None)
}

pub fn can(conn: &Connection, area: &str, op: Op) -> CoreResult<bool> {
    Ok(refusal(conn, area, op)?.is_none())
}

fn denied(message: impl Into<String>) -> CoreError {
    CoreError::new("not_allowed", message)
}

/// Che cosa fa uno strumento. Riscrivere un giorno del diario può togliere voci: serve anche «eliminare».
pub fn ops(conn: &Connection, tool: &Tool) -> CoreResult<Vec<Op>> {
    Ok(match tool.cmd {
        _ if !tool.write => vec![Op::Read],
        "context.forget" | "brain.profile.delete" | "pantry.batch.discard" => vec![Op::Delete],
        cmd if undo::deletable(cmd).is_some() => vec![Op::Delete],
        "nutrition.diary.rewrite_day" | "nutrition.diary.rewrite_undo" => vec![Op::Write, Op::Delete],
        // Importare un piano toglie quello che c'è.
        "nutrition.plan.import" if replaces_plan(conn)? => vec![Op::Write, Op::Delete],
        _ => vec![Op::Write],
    })
}

fn replaces_plan(conn: &Connection) -> CoreResult<bool> {
    Ok(conn.query_row("SELECT EXISTS(SELECT 1 FROM main.plan_items)", [], |r| r.get(0))?)
}

/// Le aree che uno strumento tocca: servono tutte.
pub fn areas(tool: &Tool) -> Vec<&'static str> {
    let mut out = match tool.area {
        Area::Base | Area::Context | Area::Notes | Area::Docs => vec![],
        Area::Training => vec!["training"],
        Area::Nutrition => vec!["nutrition"],
        Area::Health => vec!["health"],
        Area::Mind => vec!["mind"],
        // Il Diario chiuso non chiude la giornata: la risposta lo omette (`without_mind`).
        // Salute per prima: senza il suo permesso accendere pasti e allenamenti non basterebbe, e il messaggio manderebbe nel posto sbagliato.
        Area::All => vec!["health", "training", "nutrition"],
    };
    // Peso, misure, passi e foto stanno in Allenamento e Nutrizione ma sono dati di Salute.
    if BODY.contains(&tool.cmd) {
        out.push("health");
    }
    out
}

/// Il cancello di ogni chiamata, tranne le note di contesto (`allowed_context`).
pub fn allowed(conn: &Connection, tool: &Tool) -> CoreResult<()> {
    if !enabled(conn)? {
        return Err(denied("Il collegamento MCP è spento. In WellCraft: Impostazioni → La tua IA."));
    }
    let ops = ops(conn, tool)?;
    // `imposta_tutto`, il ping e le impostazioni generali: basta l'interruttore generale.
    // Il profilo parla di allenamento e di tavola: basta una delle due aree.
    if tool.cmd.starts_with("brain.profile.") {
        return any(conn, &["training", "nutrition"], ops[0]);
    }
    // Aspetto e unità non sono di un'area: li cambia chi può modificare almeno qualcosa. Le chiavi di un'area: `allowed_key`.
    if tool.area == Area::Base && tool.write {
        return any(conn, &["training", "nutrition", "health", "mind"], Op::Write);
    }
    // Il ripristino segue l'area della voce (`trash.restore` in `call`).
    if tool.cmd == "trash.list" || tool.cmd == "trash.restore" {
        return any(conn, &["training", "nutrition", "health", "mind"], ops[0]);
    }
    if tool.area == Area::Docs {
        return any(conn, &["training", "nutrition"], ops[0]);
    }
    if tool.area == Area::Notes {
        return any(conn, &["training", "nutrition", "health"], ops[0]);
    }
    for area in areas(tool) {
        for op in &ops {
            if let Some(why) = refusal(conn, area, *op)? {
                return Err(denied(why));
            }
        }
    }
    Ok(())
}

fn any(conn: &Connection, areas: &[&str], op: Op) -> CoreResult<()> {
    let mut first = None;
    for a in areas {
        match refusal(conn, a, op)? {
            None => return Ok(()),
            Some(why) => first = first.or(Some(why)),
        }
    }
    Err(denied(first.unwrap_or_default()))
}

/// Un'impostazione che appartiene a un'area la cambia solo chi può modificare quell'area. Le scadenze sono di Salute: senza
/// il suo permesso l'IA non ne spegne gli avvisi, né tutti gli avvisi insieme.
pub fn allowed_key(conn: &Connection, key: &str, on: bool) -> CoreResult<()> {
    let area = match key {
        "reminders.deadlines" => "health",
        "reminders.enabled" if !on => "health",
        _ => match key.split_once('.') {
            Some(("training", _)) => "training",
            Some(("areas", a)) => a,
            _ => return Ok(()),
        },
    };
    if AREAS.iter().any(|a| a.0 == area) && !can(conn, area, Op::Write)? {
        return Err(denied(format!("Impostazione non disponibile dal collegamento: {key}")));
    }
    Ok(())
}

/// Le tabelle che questa chiamata deve vedere vuote, con la condizione delle righe da mostrare lo stesso («0»: nessuna).
/// Il cestino e le modifiche dell'IA parlano di tutte e due le aree sensibili: a una lettura arrivano solo le righe di
/// quella aperta; a una scrittura restano intere, perché lì si scrive, e chi le legge le filtra per area.
pub fn hidden(conn: &Connection, write: bool) -> CoreResult<Vec<(&'static str, &'static str)>> {
    let (health, mind) = (can(conn, "health", Op::Read)?, can(conn, "mind", Op::Read)?);
    let mut out: Vec<(&'static str, &'static str)> = Vec::new();
    if !health {
        out.extend(sync::health_only_tables().into_iter().map(|t| (t, "0")));
    }
    if !mind {
        out.extend(sync::mind_tables().into_iter().map(|t| (t, "0")));
        if !write {
            out.push(("reminders", "kind NOT LIKE 'mind%'")); // un promemoria del Diario dice che il Diario si usa
        }
    }
    out.extend(match (health, mind) {
        (true, true) => vec![],
        (false, false) => vec![("ai_changes", "0"), ("health_trash", "0")],
        _ if write => vec![],
        (true, false) => vec![("ai_changes", "tbl NOT LIKE 'mind%'"), ("health_trash", "cmd NOT LIKE 'mind.%' AND cmd NOT LIKE 'reflections.%'")],
        (false, true) => vec![("ai_changes", "tbl LIKE 'mind%'"), ("health_trash", "cmd LIKE 'mind.%' OR cmd LIKE 'reflections.%'")],
    });
    Ok(out)
}

/// Le tabelle leggibili ma non modificabili: nessuno strumento di altre aree deve poterle cambiare di riflesso.
pub fn locked(conn: &Connection, tool: &Tool) -> CoreResult<Vec<&'static str>> {
    let mut out = Vec::new();
    if !tool.write || tool.cmd == "trash.restore" {
        return Ok(out);
    }
    let mine = areas(tool);
    for (area, tables) in [("health", sync::health_only_tables()), ("mind", sync::mind_tables())] {
        // Uno strumento dell'area è già passato dal cancello con il permesso giusto (per esempio solo «eliminare»).
        if !mine.contains(&area) && can(conn, area, Op::Read)? && !can(conn, area, Op::Write)? {
            out.extend(tables);
        }
    }
    Ok(out)
}

/// Le aree aperte per un'operazione, per filtrare il cestino.
pub fn open(conn: &Connection, op: Op) -> CoreResult<Vec<&'static str>> {
    let mut out = Vec::new();
    for (a, _) in AREAS {
        if can(conn, a, op)? {
            out.push(*a);
        }
    }
    Ok(out)
}
