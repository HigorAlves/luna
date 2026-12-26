// A GitHub person's photo, kept so that a list of people costs GitHub one call each, not one for every draw of the list.
import type { GitHub } from "../shared/github.ts";

/** How many photos are kept, how long one is, and how long the lack of one is. */
const PHOTOS_KEPT = 300;
const PHOTO_TTL_MS = 6 * 3_600_000;
const NO_PHOTO_TTL_MS = 30 * 60_000;
/** How many photos are fetched at once: a list of people asks for all of them together. */
const PHOTOS_AT_ONCE = 4;

export type GitHubPhoto = { bytes: Uint8Array; contentType: string };

export interface GitHubAvatarsOptions {
  github: Pick<GitHub, "avatar">;
  now?: () => Date;
}

export class GitHubAvatars {
  private readonly now: () => Date;
  /** Photos by lowercase login, oldest first; a null is a person with no photo. */
  private readonly photos = new Map<string, { photo: GitHubPhoto | null; until: number }>();
  /** A fetch under way, by lowercase login: a second ask waits for it. */
  private readonly asks = new Map<string, Promise<GitHubPhoto | null>>();
  private running = 0;
  private readonly waiting: Array<() => void> = [];

  constructor(private readonly options: GitHubAvatarsOptions) {
    this.now = options.now ?? (() => new Date());
  }

  /** A person's photo; null when there is none. A fetch that failed throws, and is not kept. */
  async avatar(login: string): Promise<GitHubPhoto | null> {
    const id = login.toLowerCase();
    const hit = this.photos.get(id);
    if (hit && hit.until > this.now().getTime()) return hit.photo;
    const asked = this.asks.get(id);
    if (asked) return asked;
    const ask = this.fetch(login)
      .then((photo) => {
        this.photos.delete(id);
        this.photos.set(id, { photo, until: this.now().getTime() + (photo ? PHOTO_TTL_MS : NO_PHOTO_TTL_MS) });
        if (this.photos.size > PHOTOS_KEPT) this.photos.delete(this.photos.keys().next().value!);
        return photo;
      })
      .finally(() => this.asks.delete(id));
    this.asks.set(id, ask);
    return ask;
  }

  /** One photo, `PHOTOS_AT_ONCE` at most at a time; the others wait their turn. */
  private async fetch(login: string): Promise<GitHubPhoto | null> {
    if (this.running >= PHOTOS_AT_ONCE) await new Promise<void>((go) => this.waiting.push(go));
    this.running++;
    try {
      return await this.options.github.avatar(login);
    } finally {
      this.running--;
      this.waiting.shift()?.();
    }
  }
}
