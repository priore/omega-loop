# Memory budget for heavy local jobs (sourced by lib.sh and vm.sh). From 48 GiB of installed RAM, jobs may run
# together while their weights fit RAM minus the reserve max(8 GiB, RAM/4). All sizes in MiB. Every function fails
# when it cannot tell, and the caller then behaves as on a smaller Mac (one job at a time, models unloaded).
# shortcut: the reserve, the x1.2 / x1.3 factors, the 4 GiB of dotnet and godot and the VM +1 GiB are untuned
# guesses; tune them on a Mac with 48 GB or more.

mem_budget() {
  local r h g=1073741824
  r=$(sysctl -n hw.memsize 2>/dev/null)
  [[ "$r" =~ ^[0-9]{1,15}$ ]] && ((10#$r >= 48 * g)) || return 1
  h=$((10#$r / 4)); ((h >= 8 * g)) || h=$((8 * g))
  echo $(((10#$r - h) / 1048576))
}

# mem_admit($dir, $share[, $mine]): perl, prefixed to the lock scripts. Adds up the weights of the running jobs
# (recorded in the held qwen.kind.*.lock files) and of what is resident, and returns (fits, handle of our kind lock,
# our weight, admission lock). The caller takes its locks and then drops the admission handle. fits is -1 when the job
# fits but another shell's exclusive job is waiting (qwen.wait, holding its pid, written in the last 20 s): it must yield. An admission lock that
# stays taken for 5 s means not fitting.
MEM_ADMIT_PL='
use Fcntl qw(:flock);
sub mem_admit {
  my ($dir, $share, $mine) = @_;
  my ($kind, $own, $budget, $qwen, @res) = split " ", $share;
  my %res = map { split /=/ } @res;
  # one admission at a time, so two jobs never count the same free memory
  my $adm;
  open($adm, ">>", "$dir/qwen.mem.lock") or return;
  my $tries = 0;
  until (flock($adm, LOCK_EX | LOCK_NB)) { return (0, undef, 0, undef) if ++$tries > 50; select(undef, undef, undef, 0.1) }
  my ($fits, $sum) = (1, $res{other} || 0);  # other resident models: on top of Qwen, loaded or estimated
  for my $k (qw(qwen dt dotnet godot vm)) {
    my $w = $res{$k} || 0;
    my $held = 0;
    if ($k eq $kind) {
      unless ($mine) { open($mine, "+>>", "$dir/qwen.kind.$k.lock") or return }
      $w = $own if $own > $w;
    } else {
      open(my $h, "+>>", "$dir/qwen.kind.$k.lock") or return;
      unless (flock($h, LOCK_SH | LOCK_NB)) {  # a running job: its recorded weight
        seek($h, 0, 0); $held = int(<$h> // 0); $fits = 0 unless $held; $w = $held if $held > $w;
      }
    }
    # a VM that cannot be weighed (-1) is covered only by the session holding the vm lock
    if (($res{$k} || 0) < 0 && !$held) { $fits = 0 }
    if ($k eq "qwen" && $kind ne "qwen") {
      # a VM stays up while Magnitude jobs come and go: their model is reserved from the start
      $w = $qwen if $kind eq "vm" && $qwen > $w;
      # a Magnitude Qwen job runs under its own lock and may not have loaded its model yet
      open(my $m, ">>", "$dir/qwen.magnitude.lock") or return;
      unless (flock($m, LOCK_SH | LOCK_NB)) { $fits = 0 unless $qwen; $w = $qwen if $qwen > $w }
    }
    $sum += $w;
  }
  $fits = 0 if $sum > $budget;
  if ($fits && time - ((stat "$dir/qwen.wait")[9] // 0) < 20) {
    my $who = ""; if (open(my $w, "<", "$dir/qwen.wait")) { $who = <$w> // "" }
    $fits = -1 if $who ne getppid() . "\n";  # our own marker never stops us
  }
  return ($fits, $mine, $own, $adm);
}
'

mem_lim() { perl -e 'alarm 15; exec @ARGV' "$@" 2>/dev/null; }

# mem_json <magnitude|qwen|lms|ollama>: reads that server's JSON, prints MiB: "<Qwen> <other>" resident models, or for
# qwen the estimate of the largest Qwen
mem_json() {
  python3 -I -c 'import json,sys
d=json.load(sys.stdin); kind=sys.argv[1]
def need(m): return ((m.get("servingState") or {}).get("assessment") or {}).get("memory", {}).get("totalRequiredBytes")
def up(m): return ((m.get("acquisitionState") or {}).get("residencyState") or {}).get("_tag") not in (None, "Stopped", "Failed")
def mib(n): return int(n // 1048576)
if kind == "qwen": print(mib(max([need(m) or m["storageBytes"] * 1.3 for m in d["models"] if "qwen" in m["modelId"].lower()], default=0))); sys.exit()
if kind == "magnitude": found = [(m["modelId"], m["servingState"]["assessment"]["memory"]["totalRequiredBytes"]) for m in d["models"] if up(m)]
elif kind == "lms": found = [("%s %s %s" % (m.get("modelKey"), m.get("identifier"), m.get("path")), m["sizeBytes"] * 1.3) for m in d]
else: found = [("%s %s" % (m.get("name"), m.get("model")), m["size"] * 1.3) for m in d["models"]]
print(*(mib(sum(n for name, n in found if ("qwen" in name.lower()) == q)) for q in (True, False)))' "$1" 2>/dev/null
}

# Magnitude's model list, only when its server answers (the CLI is never used to start it)
mem_magnitude() {
  mem_lim curl -sf -m 2 -o /dev/null http://localhost:10100/inference/v1/models || return 2
  mem_lim magnitude models list --json
}

# "<Qwen> <other>" LLM models resident now in Magnitude, LM Studio and Ollama, idle ones too. "0 0" = none.
mem_llm_resident() {
  local qwen=0 other=0 q o out rc
  out=$(mem_magnitude); rc=$?
  if [ $rc != 2 ]; then
    [ $rc = 0 ] || return 1
    out=$(printf '%s' "$out" | mem_json magnitude) || return 1
    read -r q o <<< "$out"; qwen=$((qwen + q)); other=$((other + o))
  fi
  if pgrep -f 'LM Studio\.app/Contents/MacOS|(^|/)llmster( |$)' >/dev/null; then
    out=$(mem_lim lms ps --json) && out=$(printf '%s' "$out" | mem_json lms) || return 1
    read -r q o <<< "$out"; qwen=$((qwen + q)); other=$((other + o))
  fi
  if pgrep -x ollama >/dev/null || pgrep -x Ollama >/dev/null; then
    out=$(mem_lim curl -sf -m 5 http://localhost:11434/api/ps) && out=$(printf '%s' "$out" | mem_json ollama) || return 1
    read -r q o <<< "$out"; qwen=$((qwen + q)); other=$((other + o))
  fi
  echo "$qwen $other"
}

# The largest Qwen GGUF of LM Studio (all its shards) x1.3: an upper bound for whichever one is loaded
# shortcut: a models folder moved in the LM Studio settings is not followed (weight then unknown)
mem_gguf() {
  python3 -I -c 'import os,re,sys
size={}
for d,_,files in os.walk(sys.argv[1], followlinks=True):
    for f in files:
        p=os.path.join(d,f); low=os.path.relpath(p,sys.argv[1]).lower()
        if low.endswith(".gguf") and "qwen" in low and "mmproj" not in low:
            k=re.sub(r"-\d{5}-of-\d{5}(?=\.gguf$)", "", p)
            size[k]=size.get(k,0)+os.path.getsize(p)
print(int(max(size.values(),default=0)*1.3//1048576))' "${OMEGA_LMS_MODELS:-$HOME/.lmstudio/models}" 2>/dev/null
}

# mem_qwen <resident Qwen MiB>: weight of a Qwen job, loaded or not; fails when no source knows it. Magnitude's estimate,
# else the GGUF file (not for an Ollama client: its blobs carry no model name)
mem_qwen() {
  local n=0 out
  if out=$(mem_magnitude); then n=$(printf '%s' "$out" | mem_json qwen) || n=0; fi
  if [ "${n:-0}" = 0 ] && [[ "${ANTHROPIC_BASE_URL:-}" != *:11434* ]]; then n=$(mem_gguf) || n=0; fi
  (($1 > n)) && n=$1
  ((n > 0)) && echo "$n"
}

# Draw Things: files of the model its API reports as current, x1.2. Fails when it is not running (no current model),
# its API does not answer, or the model's encoder and VAE are not known.
# shortcut: a request that names another model is weighed as the current one
mem_dt() {
  mem_lim curl -sf -m 5 http://localhost:7860/ | python3 -I -c 'import json,os,sys
d=json.load(sys.stdin); root=sys.argv[1]
m=d["model"]
try: custom=json.load(open(os.path.join(root,"custom.json")))
except Exception: custom=[]
e=next((c for c in custom if c.get("file")==m), None)
if e: files=[m]+[e[k] for k in ("text_encoder","clip_encoder","autoencoder","t5_encoder") if e.get(k)]+list(e.get("additional_clip_encoders") or [])
elif m.startswith("flux_2_klein_4b"): files=[m,"qwen_3_4b_q8p.ckpt","flux_2_vae_f16.ckpt"]  # built in: not in custom.json
else: sys.exit(1)
files+=[x["file"] for x in (d.get("loras") or [])+(d.get("controls") or []) if x.get("file")]
files+=[d[k] for k in ("refiner_model","upscaler") if d.get(k)]
total=0
for f in files:
    p=os.path.join(root,f); total+=os.path.getsize(p)
    if os.path.exists(p+"-tensordata"): total+=os.path.getsize(p+"-tensordata")
print(int(total*1.2//1048576))' "${OMEGA_DT_MODELS:-$HOME/Library/Containers/com.liuliu.draw-things/Data/Documents/Models}" 2>/dev/null
}

# mem_vm <type> <cli> <name>: configured RAM of that VM plus 1 GiB
mem_vm() {
  local n="" f
  case "$1" in
    parallels) n=$(mem_lim "$2" list -a -i "$3" | sed -n 's/^ *memory size=\([0-9]*\)Mb.*/\1/p' | head -1) ;;
    vmware) n=$(sed -n 's/^memsize *= *"\([0-9]*\)".*/\1/p' "$3" 2>/dev/null) ;;
    utm) for f in "$HOME"/Library/Containers/*/Data/Documents/"$3".utm/config.plist; do
        [ ! -f "$f" ] || n=$(plutil -extract System.MemorySize raw -o - "$f" 2>/dev/null)
      done ;;
  esac
  [[ "$n" =~ ^[1-9][0-9]{0,6}$ ]] && echo $((n + 1024))
}

# VMs running outside vm.sh: only Parallels ones can be weighed
mem_vm_resident() {
  local names n total=0 name
  pgrep -f '[p]rl_vm_app|[v]mware-vmx|[Q]EMULauncher' >/dev/null || { echo 0; return; }
  pgrep -f '[v]mware-vmx|[Q]EMULauncher' >/dev/null && return 1
  names=$(mem_lim prlctl list -o name | sed -e 1d -e 's/ *$//')
  [ -n "$names" ] || return 1
  while IFS= read -r name; do
    n=$(mem_vm parallels prlctl "$name") || return 1
    total=$((total + n))
  done <<< "$names"
  echo $total
}

# mem_share <qwen|dt|dotnet|godot> | vm <type> <cli> <name>: "<kind> <weight> <budget> <qwen weight or 0> qwen=N other=N
# dt=N vm=N" for mem_admit
mem_share() {
  local budget own llm other dt=0 vm qwen
  case "$1" in qwen|dt|dotnet|godot|vm) ;; *) return 1 ;; esac
  budget=$(mem_budget) || return 1
  llm=$(mem_llm_resident) || return 1
  read -r llm other <<< "$llm"
  if pgrep -x DrawThings >/dev/null; then dt=$(mem_dt) || return 1; fi
  vm=$(mem_vm_resident) || vm=-1
  qwen=$(mem_qwen "$llm") || qwen=0
  case "$1" in
    qwen) own=$qwen ;;
    dt) own=$dt ;;
    vm) own=$(mem_vm "$2" "$3" "$4") || return 1 ;;
    *) own=4096 ;;
  esac
  ((own > 0)) || return 1
  echo "$1 $own $budget $qwen qwen=$llm other=$other dt=$dt vm=$vm"
}
