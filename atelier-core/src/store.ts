import type { Account, CharacterCard, ChatSession, ModelSpec, Preset, Store } from "./types.ts";

/**
 * In-memory reference implementation used by the demo and unit tests.
 * Production swaps in:
 *   - macOS desktop: SQLite (better-sqlite3 / Drizzle) under ~/Library/Application Support/
 *   - Web server:    PostgreSQL via Drizzle / Supabase
 * The Store interface is the only contract both clients depend on.
 */
export class MemoryStore implements Store {
  private characters = new Map<string, CharacterCard>();
  private presets = new Map<string, Preset>();
  private sessions = new Map<string, ChatSession>();
  private models = new Map<string, ModelSpec>();
  private accounts = new Map<string, Account>();

  getCharacter(id: string): CharacterCard | undefined {
    return this.characters.get(id);
  }
  putCharacter(card: CharacterCard): void {
    this.characters.set(card.id, card);
  }
  getPreset(id: string): Preset | undefined {
    return this.presets.get(id);
  }
  putPreset(preset: Preset): void {
    this.presets.set(preset.id, preset);
  }
  getSession(id: string): ChatSession | undefined {
    return this.sessions.get(id);
  }
  putSession(session: ChatSession): void {
    this.sessions.set(session.id, session);
  }
  getModel(id: string): ModelSpec | undefined {
    return this.models.get(id);
  }
  putModel(model: ModelSpec): void {
    this.models.set(model.id, model);
  }
  getAccount(id: string): Account | undefined {
    return this.accounts.get(id);
  }
  putAccount(account: Account): void {
    this.accounts.set(account.id, account);
  }
}
