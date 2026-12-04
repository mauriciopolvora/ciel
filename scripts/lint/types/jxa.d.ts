interface JxaElement {
  [property: string]: () => string | number | boolean | null;
}

interface JxaWindow {
  position(): [number, number];
  size(): [number, number];
}

interface JxaWindows {
  readonly length: number;
  readonly 0: JxaWindow;
  whose(filter: { name: string }): JxaWindows;
}

interface JxaProcess {
  windows: JxaWindows & (() => Array<JxaElement>);
}

interface JxaAlertWindow {
  staticTexts: { value(): Array<string> };
  buttons: { byName(name: string): { click(): void } };
}

interface JxaListedProcess {
  name(): string;
  windows(): Array<JxaAlertWindow>;
}

interface JxaProcesses {
  (): Array<JxaListedProcess>;
  readonly length: number;
  readonly 0: JxaProcess;
  byName(name: string): JxaProcess;
  whose(filter: { unixId: number }): JxaProcesses;
}

declare function Application(name: "System Events"): { processes: JxaProcesses };

declare function delay(seconds: number): void;

interface NSRect {
  origin: { x: number; y: number };
  size: { width: number; height: number };
}

interface NSScreen {
  frame: NSRect;
  visibleFrame: NSRect;
}

declare const ObjC: { import(framework: "AppKit" | "CoreGraphics"): void };

interface CGEvent {
  readonly kind: "CGEvent";
}

interface CGPoint {
  x: number;
  y: number;
}

declare const $: {
  NSScreen: { screens: { count: number; objectAtIndex(index: number): NSScreen } };
  CGPointMake(x: number, y: number): CGPoint;
  CGEventCreateMouseEvent(source: null, type: number, point: CGPoint, button: number): CGEvent;
  CGEventPost(tap: number, event: CGEvent): void;
};
