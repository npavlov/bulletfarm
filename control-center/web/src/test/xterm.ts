/** Stands in for xterm.js, which needs layout and canvas measurements jsdom does not have. */
export class Terminal {
  static last: Terminal | undefined;
  written: string[] = [];
  cols = 80;
  rows = 24;
  constructor(public options: Record<string, unknown>) { Terminal.last = this; }
  loadAddon() {}
  open() {}
  resize(cols: number, rows: number) { this.cols = cols; this.rows = rows; }
  write(data: string) { this.written.push(data); }
  reset() { this.written = []; }
  focus() {}
  dispose() {}
  onData() { return { dispose() {} }; }
  onBinary() { return { dispose() {} }; }
  onResize() { return { dispose() {} }; }
}
