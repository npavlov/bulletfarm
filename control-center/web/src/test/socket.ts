/** A WebSocket the test plays the server of. */
export class FakeSocket {
  static OPEN = 1;
  static instances: FakeSocket[] = [];
  readyState = 1;
  sent: unknown[] = [];
  closed = false;
  onmessage: ((event: MessageEvent) => void) | null = null;
  onclose: ((event: CloseEvent) => void) | null = null;
  constructor(readonly url: string) { FakeSocket.instances.push(this); }
  send(data: unknown) { this.sent.push(data); }
  close() { this.closed = true; this.readyState = 3; }
  receive(event: unknown) { this.onmessage?.({ data: JSON.stringify(event) } as MessageEvent); }
  drop() { this.readyState = 3; this.onclose?.({ reason: "" } as CloseEvent); }
}
