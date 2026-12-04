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

interface CGWindowRef {
  readonly kind: "CGWindowList";
}

interface CGWindowInfo {
  kCGWindowOwnerPID: number;
  kCGWindowLayer: number;
  kCGWindowBounds: { X: number; Y: number; Width: number; Height: number };
}

declare const ObjC: {
  import(framework: "AppKit" | "ApplicationServices" | "CoreGraphics"): void;
  castRefToObject(ref: CGWindowRef): CGWindowRef;
  deepUnwrap(list: CGWindowRef): Array<CGWindowInfo>;
};

interface CGEvent {
  readonly kind: "CGEvent";
}

interface AXElement {
  readonly kind: "AXUIElement";
}

interface JxaRef<T> {
  0: T;
}

declare function Ref<T>(): JxaRef<T>;

interface CGPoint {
  x: number;
  y: number;
}

declare const $: {
  NSScreen: { screens: { count: number; objectAtIndex(index: number): NSScreen } };
  CGPointMake(x: number, y: number): CGPoint;
  CGEventCreateMouseEvent(source: null, type: number, point: CGPoint, button: number): CGEvent;
  CGEventPost(tap: number, event: CGEvent): void;
  CGWindowListCopyWindowInfo(option: number, relativeToWindow: number): CGWindowRef;
  AXUIElementCreateSystemWide(): AXElement;
  AXUIElementCopyElementAtPosition(
    system: AXElement,
    x: number,
    y: number,
    element: JxaRef<AXElement>,
  ): number;
  AXUIElementGetPid(element: AXElement, pid: JxaRef<number>): number;
};
