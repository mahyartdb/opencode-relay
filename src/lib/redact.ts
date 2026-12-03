/**
 * Keeping a secret out of a message.
 *
 * A failure that mentions a token is a failure that hands the token to whoever
 * reads the message, so every message that can carry one goes through here
 * first. The helper lives in one place so a second copy cannot forget a case.
 */

/**
 * The shortest value worth hiding.
 *
 * A one- or two-character secret would be found inside ordinary words, and
 * replacing it there would turn the message into something unreadable.
 */
const MIN_SECRET_LENGTH = 3

/** Takes every secret out of a text, so it can be shown or logged. */
export function redact(text: string, secrets: readonly (string | undefined)[]): string {
  let out = text
  // Longest first: a secret that contains another one would otherwise be cut
  // apart by the shorter match, and its remaining part would stay in the text.
  const ordered = [...secrets].filter(
    (secret): secret is string => secret !== undefined && secret.length >= MIN_SECRET_LENGTH,
  )
  ordered.sort((left, right) => right.length - left.length)
  for (const secret of ordered) {
    out = out.split(secret).join("***")
  }
  return out
}