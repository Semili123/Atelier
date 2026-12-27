import type { AppState, UserPersona } from "./state.ts";

function applyDefaultToUnnamedSessions(state: AppState, persona: UserPersona): void {
  for (const sessions of [Object.values(state.sessions), ...Object.values(state.chatArchives ?? {})]) {
    for (const session of sessions) {
      if (session.personaId || session.personaName || session.persona?.trim()) continue;
      session.personaId = persona.id;
      session.personaName = persona.name;
      session.personaPlacement = persona.placement;
      session.personaDepth = persona.depth;
    }
  }
}

/** A single local login identity, independent of per-chat persona selection. */
export function loginPersona(state: AppState): UserPersona | undefined {
  const personas = state.userPersonas ?? [];
  const persona = personas.find(p => p.id === state.loginPersonaId) ??
    personas.find(p => p.id === state.defaultPersonaId) ?? personas.find(p => p.name.trim());
  if (persona && state.loginPersonaId !== persona.id) {
    state.loginPersonaId = persona.id;
    applyDefaultToUnnamedSessions(state, persona);
  }
  return persona;
}

export function syncLoginPersona(state: AppState): void {
  const persona = loginPersona(state);
  if (!persona) return;
  persona.name = persona.name.trim();
  for (const sessions of [Object.values(state.sessions), ...Object.values(state.chatArchives ?? {})]) {
    for (const session of sessions) {
      if (session.personaId === persona.id) session.personaName = persona.name;
    }
  }
}

export function logInWithName(state: AppState, name: string, newPersonaId: string): boolean {
  const clean = name.trim().slice(0, 40);
  if (!clean) return false;
  let persona = loginPersona(state);
  if (!persona) {
    persona = { id: newPersonaId, name: clean, description: "", placement: "story", depth: 4 };
    (state.userPersonas ??= []).push(persona);
    state.loginPersonaId = persona.id;
    applyDefaultToUnnamedSessions(state, persona);
  }
  persona.name = clean;
  if (!state.defaultPersonaId) state.defaultPersonaId = persona.id;
  state.onboardingComplete = true;
  syncLoginPersona(state);
  return true;
}

export function renderLogin(name: string, canCancel: boolean, escape: (value: string) => string): string {
  return `<main class="login-page">
    <div class="login-drag-region" data-tauri-drag-region></div>
    <section class="login-art" aria-hidden="true">
      <div class="login-art-orbit orbit-one"></div><div class="login-art-orbit orbit-two"></div>
      <div class="login-art-content"><div class="login-art-mark">A</div><div class="login-art-brand">Atelier</div>
      <p>角色与故事，从这里开始。</p></div>
    </section>
    <section class="login-form-wrap">
      <form id="name-setup-form" class="login-form">
        <div class="login-eyebrow">ATELIER · LOCAL PROFILE</div>
        <h1>设置本机身份</h1>
        <p class="hint">名字仅保存在本机，可随时在右上角修改。</p>
        <label class="field"><span>用户名</span><input id="initial-user-name" name="name" maxlength="40" required autocomplete="nickname" placeholder="输入用户名" value="${escape(name)}" /></label>
        <button class="primary-btn" type="submit">进入工作区</button>
        ${canCancel ? '<button class="ghost-btn" type="button" data-action="cancel-login">取消</button>' : ""}
        <p class="hint login-note">本机资料保存在本地。无需密码。</p>
      </form>
    </section>
  </main>`;
}
