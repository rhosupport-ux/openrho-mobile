/** Counts in memory only, in windows of a minute. Keys are hashes or addresses; the first request of a new minute drops them all. */
export class Limiter {
  private counts = new Map<string, number>()
  private window = 0

  constructor(
    private readonly max: number,
    private readonly now: () => number = Date.now,
    private readonly maxKeys = 50_000,
  ) {}

  async limit({ key }: { key: string }): Promise<{ success: boolean }> {
    const window = Math.floor(this.now() / 60_000)
    if (window !== this.window) {
      this.window = window
      this.counts.clear()
    }
    const count = (this.counts.get(key) ?? 0) + 1
    // Full means a flood: the key not seen for longest goes, so a flood never shuts a new caller out.
    this.counts.delete(key)
    if (this.counts.size >= this.maxKeys) this.counts.delete(this.counts.keys().next().value!)
    this.counts.set(key, count)
    return { success: count <= this.max }
  }
}
