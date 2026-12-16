export function isLocalOrigin(hostname: string): boolean {
  const host = hostname.toLowerCase().replace(/\.$/, "");
  return host === "localhost" || host.endsWith(".localhost") || /^127(?:\.\d{1,3}){3}$/.test(host) || host === "[::1]";
}

/** Whether a listen address ("127.0.0.1:7788", "0.0.0.0:9000", "[::1]:7788") accepts this machine only. */
export function listensLocally(listen: string): boolean {
  return isLocalOrigin(listen.replace(/:\d+$/, ""));
}
