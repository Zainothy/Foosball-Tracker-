import { useEffect, useState } from "react";
import {
  registerAccount,
  signInWithUsername,
  signOutAdmin,
  createProfileRequest,
  createGameSubmission,
  listGameSubmissions,
  reviewGameSubmission,
  setProfileCustomization,
  refreshAccountProfile,
  listMyProfileRequests,
  PROFILE_ACCENTS,
} from "../authClient";

export function AccountAuthModal({ onClose, onAuthenticated, showToast }) {
  const [mode, setMode] = useState("signin");
  const [username, setUsername] = useState("");
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  async function submit(e) {
    e.preventDefault(); if (busy) return;
    setBusy(true); setError("");
    const result = mode === "signin"
      ? await signInWithUsername(username, password)
      : await registerAccount(username, password);
    setBusy(false);
    if (result.error) { setError(result.error); return; }
    onAuthenticated(result.profile);
    showToast?.(mode === "signin" ? "Signed in. Claim your player, personalize your profile, and submit games for review." : "Account ready. Next, claim your player profile, personalize your profile, and submit games for review.", "ok");
  }
  return <div className="account-auth">
    <div className="card-header"><h2 className="card-title">{mode === "signin" ? "Sign in" : "Create your league account"}</h2></div>
    <form onSubmit={submit} style={{padding:16}}>
      <p className="xs text-dd" style={{marginBottom:14}}>{mode === "signin" ? "Use your username and password to open your profile and submit games." : "You can browse without an account. Create one when you want to claim a profile or send a game for review."}</p>
      <div className="field"><label className="lbl" htmlFor="account-username">Username</label><input id="account-username" className="inp" autoComplete="username" value={username} onChange={e=>setUsername(e.target.value)} required /></div>
      <div className="field"><label className="lbl" htmlFor="account-password">Password</label><input id="account-password" className="inp" type="password" autoComplete={mode === "signin" ? "current-password" : "new-password"} value={password} onChange={e=>setPassword(e.target.value)} minLength={8} required /></div>
      {error && <div className="msg msg-e" role="alert">{error}</div>}
      <button className="btn btn-p w-full mt16" disabled={busy}>{busy ? "Working…" : mode === "signin" ? "Sign in" : "Create account"}</button>
      <button type="button" className="btn btn-g w-full mt8" onClick={()=>{setMode(mode === "signin" ? "register" : "signin");setError("");}}>{mode === "signin" ? "Create an account" : "I already have an account"}</button>
    </form>
  </div>;
}

export function GuestAccountPrompt({ onOpenAccount, onContinue }) {
  const [dismissed, setDismissed] = useState(() => localStorage.getItem("ft_account_prompt_dismissed") === "1");
  if (dismissed) return null;
  return <aside className="account-prompt card" aria-label="Account prompt">
    <div><strong>Make this your league profile</strong><p className="xs text-dd">Claim your player, personalise your profile, and submit games for approval.</p></div>
    <div className="fac" style={{gap:8,flexWrap:"wrap"}}><button className="btn btn-p btn-sm" onClick={onOpenAccount}>Create account</button><button className="btn btn-g btn-sm" onClick={onOpenAccount}>Sign in</button><button className="btn btn-sm" onClick={()=>{localStorage.setItem("ft_account_prompt_dismissed","1");setDismissed(true);onContinue?.();}}>Continue as guest</button></div>
  </aside>;
}

const ACCENT_SWATCHES = { amber: "#e8b84a", mint: "#7cd9a5", coral: "#e08a72", violet: "#a78bd9", sky: "#6fb8d9", gold: "#d4af37" };

function ProfileCustomizationCard({ profile, showToast, onSaved }) {
  const [nickname, setNickname] = useState(profile.display_nickname || "");
  const [accent, setAccent] = useState(profile.accent || "amber");
  const [avatarPath, setAvatarPath] = useState(profile.avatar_path || null);
  const [busy, setBusy] = useState(false);
  const [saved, setSaved] = useState(false);

  async function save() {
    setBusy(true); setSaved(false);
    const result = await setProfileCustomization(nickname.trim(), accent, avatarPath);
    setBusy(false);
    if (result.error) { showToast?.(result.error, "err"); return; }
    setSaved(true);
    onSaved?.(result.profile);
    window.dispatchEvent(new CustomEvent("ft-public-player-customization", { detail: result.profile }));
    showToast?.("Profile updated", "ok");
  }

  async function uploadAvatar(file) {
    if (!file) return;
    if (!file.type.startsWith("image/") || file.size > 10 * 1024 * 1024) return showToast?.("Choose an image smaller than 10 MB", "err");
    setBusy(true);
    let path;
    try {
      const image = await createImageBitmap(file);
      const scale = Math.min(1, 512 / Math.max(image.width, image.height));
      const canvas = document.createElement("canvas");
      canvas.width = Math.max(1, Math.round(image.width * scale));
      canvas.height = Math.max(1, Math.round(image.height * scale));
      canvas.getContext("2d").drawImage(image, 0, 0, canvas.width, canvas.height);
      image.close();
      const blob = await new Promise((resolve) => canvas.toBlob(resolve, "image/webp", 0.82));
      if (!blob || blob.size > 512 * 1024) throw new Error("Could not prepare an image under 512 KB");
      path = `${profile.user_id}/${crypto.randomUUID()}.webp`;
      const upload = await supabase.storage.from("player-avatars").upload(path, blob, { contentType: "image/webp" });
      if (upload.error) throw upload.error;
      const result = await setProfileCustomization(nickname.trim(), accent, path);
      if (result.error) throw new Error(result.error);
      if (avatarPath) await supabase.storage.from("player-avatars").remove([avatarPath]);
      setAvatarPath(path);
      setSaved(true);
      onSaved?.(result.profile);
      window.dispatchEvent(new CustomEvent("ft-public-player-customization", { detail: result.profile }));
      showToast?.("Profile photo updated", "ok");
    } catch (error) {
      if (path) await supabase.storage.from("player-avatars").remove([path]);
      showToast?.(error.message || "Photo upload failed", "err");
    } finally { setBusy(false); }
  }

  async function removeAvatar() {
    setBusy(true);
    const result = await setProfileCustomization(nickname.trim(), accent, null);
    setBusy(false);
    if (result.error) return showToast?.(result.error, "err");
    if (avatarPath) await supabase.storage.from("player-avatars").remove([avatarPath]);
    setAvatarPath(null);
    onSaved?.(result.profile);
    window.dispatchEvent(new CustomEvent("ft-public-player-customization", { detail: result.profile }));
    showToast?.("Profile photo removed", "ok");
  }

  const avatarUrl = avatarPath ? supabase.storage.from("player-avatars").getPublicUrl(avatarPath).data.publicUrl : null;

  return (
    <section className="card account-profile-card">
      <div className="card-header">
        <h2 className="card-title">Profile</h2>
        <span className="xs text-dd">Nickname and accent color -- your canonical roster name always stays visible too.</span>
      </div>
      <div style={{ padding: 16 }}>
        <div className="profile-preview" style={{ borderColor: ACCENT_SWATCHES[accent] }}>
          <span className="profile-preview-avatar" style={{ background: ACCENT_SWATCHES[accent], color: "#101510", boxShadow: `0 0 0 4px ${ACCENT_SWATCHES[accent]}44`, overflow: "hidden" }}>{avatarUrl ? <img src={avatarUrl} alt="" style={{ width: "100%", height: "100%", objectFit: "cover" }} /> : (nickname || profile.username || "?").charAt(0).toUpperCase()}</span>
          <div>
            <div className="profile-preview-name">{nickname.trim() || profile.username}</div>
            <div className="xs text-dd">{profile.username}</div>
          </div>
        </div>
        <div className="field mt12"><span className="lbl">Profile photo</span><div className="fac"><label className="btn btn-g btn-sm">Upload image<input type="file" accept="image/png,image/jpeg,image/webp" disabled={busy} onChange={(e) => { uploadAvatar(e.target.files?.[0]); e.target.value = ""; }} hidden /></label>{avatarPath && <button type="button" className="btn btn-sm btn-g" disabled={busy} onClick={removeAvatar}>Remove photo</button>}<span className="xs text-dd">Resized to 512 px; maximum 512 KB.</span></div></div>
        <label className="field mt12">
          <span className="lbl">Nickname</span>
          <input className="inp" maxLength={24} placeholder={profile.username} value={nickname} onChange={(e) => { setNickname(e.target.value); setSaved(false); }} />
        </label>
        <div className="lbl mt12">Accent color</div>
      <div className="accent-swatches" style={{ display: "flex", gap: 10 }}>
          {PROFILE_ACCENTS.map((a) => (
            <button
              key={a}
              type="button"
              aria-label={a}
              aria-pressed={accent === a}
              className="accent-swatch"
              style={{ background: ACCENT_SWATCHES[a], width: 30, height: 30, border: accent === a ? "3px solid #fff" : "2px solid #101510", boxShadow: accent === a ? `0 0 0 2px ${ACCENT_SWATCHES[a]}` : "none" }}
              onClick={() => { setAccent(a); setSaved(false); }}
            />
          ))}
        </div>
        <button className="btn btn-p mt12" disabled={busy} onClick={save}>{busy ? "Saving…" : saved ? "Saved" : "Save profile"}</button>
      </div>
    </section>
  );
}

export function AccountWorkspace({ profile, state, showToast, onSignOut, onProfileUpdated, renderGameLogger, showSubmit = false }) {
  const isStaff = ["referee", "gameadmin", "sysadmin"].includes(profile?.role);
  const [requestType, setRequestType] = useState(profile?.player_id ? "none" : "claim");
  const [selectedPlayer, setSelectedPlayer] = useState("");
  const [canonicalName, setCanonicalName] = useState("");
  const [busy, setBusy] = useState(false);
  const [requests, setRequests] = useState([]);
  const [refreshing, setRefreshing] = useState(false);
  const players = state?.players || [];
  async function loadRequests() { const result = await listMyProfileRequests(); if (!result.error) setRequests(result.requests); }
  useEffect(() => { loadRequests(); }, []);
  async function refreshProfile() {
    setRefreshing(true);
    const result = await refreshAccountProfile();
    setRefreshing(false);
    if (result.error) return showToast?.(result.error, "err");
    onProfileUpdated?.(result.profile);
    await loadRequests();
    showToast?.(result.profile?.player_id ? "Player profile linked" : "Account status refreshed", "ok");
  }
  async function sendRequest() {
    if (requestType === "claim" && !selectedPlayer) return showToast?.("Choose the player profile you want to claim", "err");
    if (requestType === "create" && !canonicalName.trim()) return showToast?.("Enter the name for the new player profile", "err");
    setBusy(true);
    const result = await createProfileRequest({ type: requestType === "claim" ? "profile_claim" : "onboarding_creation", playerId: selectedPlayer || null, canonicalName: canonicalName.trim() || null });
    setBusy(false); if (result.error) return showToast?.(result.error, "err");
    await loadRequests();
    showToast?.("Request sent for staff approval", "ok");
  }
  async function submitGame(game) {
    if (!profile?.player_id) return { error: "Link your account to a player profile first." };
    return createGameSubmission({ ...game, playedAt: game.date });
  }
  return <div className="account-workspace stack">
    <div className="page-heading"><div><h1>My account</h1><p className="xs text-dd">{profile.username}{profile.player_id ? ` · Linked to ${players.find(p => p.id === profile.player_id)?.name || "your player profile"}` : " · Not linked to a player profile"}</p></div><div className="fac"><button className="btn btn-g" disabled={refreshing} onClick={refreshProfile}>{refreshing ? "Refreshing…" : "Refresh status"}</button><button className="btn btn-g" onClick={onSignOut}>Sign out</button></div></div>
    <ProfileCustomizationCard profile={profile} showToast={showToast} onSaved={onProfileUpdated} />
    {!profile.player_id && <section className="card account-claim"><div className="card-header"><h2 className="card-title">Link your player profile</h2><button className="btn btn-sm btn-g" onClick={loadRequests}>Refresh requests</button></div><div style={{padding:16}}><p className="xs text-dd">Staff approve the link so league history stays attached to the right person.</p>{requests.filter(r => ["pending", "approved"].includes(r.status)).map(r=><div className="msg msg-s mt8" key={r.id}>{r.status === "approved" ? "Approved" : "Request pending"}: {r.request_type === "onboarding_creation" ? `new player ${r.canonical_name}` : players.find(p=>p.id===r.player_id)?.name || "player profile"}. <button className="btn btn-sm btn-g" disabled={refreshing} onClick={refreshProfile}>{r.status === "approved" ? "Refresh linked profile" : "Check approval"}</button></div>)}{!requests.some(r => r.status === "pending") && <><div className="segmented" role="group" aria-label="Profile request type"><button aria-pressed={requestType === "claim"} onClick={()=>setRequestType("claim")}>Claim existing</button><button aria-pressed={requestType === "create"} onClick={()=>setRequestType("create")}>Request new</button></div>{requestType === "claim" ? <select className="inp mt12" value={selectedPlayer} onChange={e=>setSelectedPlayer(e.target.value)}><option value="">Choose your player profile…</option>{players.map(p=><option key={p.id} value={p.id}>{p.name}</option>)}</select> : <input className="inp mt12" placeholder="Canonical player name" value={canonicalName} onChange={e=>setCanonicalName(e.target.value)} />}<button className="btn btn-p mt12" disabled={busy} onClick={sendRequest}>Send for approval</button></>}</div></section>}
    {showSubmit && !isStaff && <section className="card account-submit"><div className="card-header"><h2 className="card-title">Log game</h2><span className="tag">Staff approval</span></div><div style={{padding:16}}><p className="xs text-dd">Use the full staff logger to set roles, played time, and disciplinary cards with reasons. Submissions affect standings only after approval.</p>{renderGameLogger?.({ playerId: profile.player_id, onSubmitGame: submitGame })}</div></section>}</div>;
}

export function SubmissionReviewPanel({ showToast, players = [] }) {
  const [items, setItems] = useState(null); const [error, setError] = useState(""); const [busy, setBusy] = useState("");
  async function load() { const r = await listGameSubmissions(); if (r.error) { setError(r.error); setItems([]); } else { setError(""); setItems(r.submissions); } }
  useEffect(()=>{ load(); }, []);
  async function review(id, status) { setBusy(id); const r = await reviewGameSubmission(id, status); setBusy(""); if (r.error) showToast?.(r.error,"err"); else { showToast?.(`Game ${status}`,"ok"); load(); } }
  const name = id => players.find(player => player.id === id)?.name || "Unknown player";
  const team = ids => ids?.map(name).join(" + ") || "Unknown team";
  return <div className="card" style={{marginTop:12}}><div className="card-header"><h2 className="card-title">Game submissions</h2><button className="btn btn-sm btn-g" onClick={load}>Refresh</button></div><div style={{padding:16}}>{error && <div className="msg msg-e">{error}</div>}{items === null && <div className="xs text-dd">Loading…</div>}{items?.length === 0 && !error && <div className="xs text-dd">No pending submissions.</div>}{items?.map(item=><div className="submission-row" key={item.id}><div><strong>{item.submitter_username || "Player"}</strong><div className="xs text-dd">{team(item.payload?.sideA)} {item.payload?.scoreA} – {item.payload?.scoreB} {team(item.payload?.sideB)}</div><div className="xs text-dd">{new Date(item.played_at).toLocaleString("en-GB")}</div></div><div className="fac"><button className="btn btn-sm btn-p" disabled={busy===item.id} onClick={()=>review(item.id,"approved")}>Approve</button><button className="btn btn-sm btn-d" disabled={busy===item.id} onClick={()=>review(item.id,"rejected")}>Reject</button></div></div>)}</div></div>;
}







