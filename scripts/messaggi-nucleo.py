#!/usr/bin/env python3
"""Messaggi d'errore del nucleo Rust che arrivano alla persona (CoreError e aiuti simili).

Raccoglie i letterali italiani nei punti dove si costruisce un errore, li riduce a chiavi
(`{x}` -> `%@`) e scrive `apple/App/CoreMessages.swift`, l'elenco dei modelli con segnaposto che
`L10n.core` usa per tradurre i messaggi con parametri. I messaggi senza parametri si traducono
direttamente dal catalogo (la chiave è il testo italiano).

Uso: python3 scripts/messaggi-nucleo.py            riscrive CoreMessages.swift
     python3 scripts/messaggi-nucleo.py --verifica  controlla che il file sia aggiornato e che ogni chiave abbia l'inglese
"""
import sys
import re, json, pathlib, collections
import testi_swift as T
ROOT=pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0,str(ROOT/"scripts"))
def lits(text):
    i,n=0,len(text)
    while i<n:
        c=text[i]
        if text.startswith("//",i):
            j=text.find("\n",i); i=n if j<0 else j
        elif text.startswith("/*",i):
            j=text.find("*/",i); i=n if j<0 else j+2
        elif c=="'" :
            # char literal or lifetime
            m=re.match(r"'(\\.|[^\\'])'",text[i:]); i+= m.end() if m else 1
        elif c=='r' and re.match(r'r#*"',text[i:i+6]) and (i==0 or not (text[i-1].isalnum() or text[i-1]=='_')):
            m=re.match(r'r(#*)"',text[i:]); h=m.group(1); st=i+m.end(); end=text.find('"'+h,st)
            yield i,end+1+len(h),text[st:end]; i=end+1+len(h)
        elif c=='"':
            j=i+1
            while text[j]!='"':
                j+= 2 if text[j]=="\\" else 1
            yield i,j+1,text[i+1:j]; i=j+1
        else: i+=1
def unesc(s):
    return s.replace("\\n","\n").replace('\\"','"').replace("\\'","'").replace("\\\\","\\").replace("\\u{2019}","’")
def collect():
    out=[]
    for p in sorted((ROOT/"core/src").rglob("*.rs")):
        if "tests" in p.name or p.name.endswith("_tests.rs"): continue
        t=p.read_text(encoding="utf-8")
        # Le prove cominciano dal primo modulo: un `#[cfg(test)]` su una sola funzione può stare a metà del codice vero.
        k=min((t.find(x) for x in ("#[cfg(test)]\nmod ","#[cfg(test)]\npub(crate) mod ") if x in t),default=-1)
        if k>=0: t=t[:k]
        for s,e,body in lits(t):
            b=unesc(body)
            if len(b)<8 or " " not in b: continue
            if T.looks_italian(re.sub(r"\{[^{}]*\}","{}",b)):
                line=t.count("\n",0,s)+1
                out.append((str(p.relative_to(ROOT)),line,b,t[max(0,s-60):s]))
    return out

CONTEXT=re.compile(r'((?:CoreError|Self)::new\("[a-z_0-9.]+",\s*(format!\()?|\b(bad|invalid|fail|not_allowed|invalid_file|relay_error\(&?\w+,)\s*\(?\s*(&?format!\()?|Err\(\s*(format!\()?|\.ok_or_else\(\|\|\s*\w+\(\s*(format!\()?|\.ok_or\(\s*\w+\(\s*|\berrors\.push\(\s*format!\(\s*)$')
# Il generatore di schede racconta che cosa ha fatto: avvisi, scelte considerate e nome proposto si leggono nell'app come gli errori.
RACCONTO=re.compile(r'(warnings\.push\(|"name": (if p\.sessions == 1 \{ )?|goal_label\(&p\.goal\)\) \} else \{ )(format!\()?$')
SWIFT=ROOT/"apple/App/CoreMessages.swift"

def scelte():
    """Le righe di `applied` in smart.rs, dove ogni testo è una frase per la persona."""
    t=(ROOT/"core/src/smart.rs").read_text(encoding="utf-8"); i=t.index("fn applied("); j=t.index("\n}\n",i)
    return range(t.count("\n",0,i)+1,t.count("\n",0,j)+2)

def chiavi():
    out=[]
    for f,line,b,pre in collect():
        if "/bin/" in f or "exercise_figures" in f or "privacy.rs" in f: continue
        if not CONTEXT.search(pre) and not (f.endswith("smart.rs") and (RACCONTO.search(pre) or line in scelte())): continue
        k=re.sub(r"\{[^{}]*\}","%@",b)
        if k not in out: out.append(k)
    return out

def swift(keys):
    modelli=[k for k in keys if "%@" in k]
    righe=",\n".join("    "+json.dumps(k,ensure_ascii=False) for k in modelli)
    return ("// Generato da scripts/messaggi-nucleo.py: non modificare a mano.\n"
            "// Modelli dei messaggi del nucleo con parametri (il `{x}` del Rust è `%@`).\n"
            "enum CoreMessages {\n    static let templates: [String] = [\n"+righe+"\n    ]\n}\n")

if __name__=="__main__":
    ks=chiavi(); testo=swift(ks)
    if "--verifica" in sys.argv:
        cat=json.load(open(ROOT/"apple/App/Localizable.xcstrings"))["strings"]
        err=[]
        if not SWIFT.exists() or SWIFT.read_text(encoding="utf-8")!=testo: err.append("CoreMessages.swift non è aggiornato: lanciare scripts/messaggi-nucleo.py")
        manca=[k for k in ks if "en" not in cat.get(k,{}).get("localizations",{})]
        if manca: err.append(f"{len(manca)} messaggi del nucleo senza inglese, per esempio {manca[0]!r}")
        for e in err: print("ERRORE",e)
        print(f"messaggi del nucleo: {len(ks)} ({sum('%@' in k for k in ks)} con parametri)")
        sys.exit(1 if err else 0)
    SWIFT.write_text(testo,encoding="utf-8"); print(f"scritto {SWIFT.name}: {len(ks)} messaggi")
