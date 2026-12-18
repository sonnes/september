/**
 * What a page view may say about where the user is.
 *
 * September counts pages on the web, and a September address often carries a
 * name: `/spaces/amma/talk` is who the user talks to, and a note slug is what
 * they mean to say. Those words are the user's. A route with a name in it is
 * reported by its shape, so the count says a space was opened without saying
 * whose.
 */

/**
 * The routes whose parameters we wrote ourselves.
 *
 * A guide slug is our own writing. Reporting it costs the user nothing and
 * answers a question worth asking: which guide is read.
 */
export const OWN_PARAMETER_ROUTES = new Set(['/help/$guideSlug']);

/**
 * The path to report for a resolved route.
 *
 * `pattern` is the matched route's `fullPath` — `/spaces/$slug/talk` — which
 * is the address with the names taken out of it.
 */
export function analyticsPath(
  pattern: string | undefined,
  pathname: string,
): string {
  if (!pattern) return '/';
  if (!pattern.includes('$')) return pathname;
  return OWN_PARAMETER_ROUTES.has(pattern) ? pathname : pattern;
}
