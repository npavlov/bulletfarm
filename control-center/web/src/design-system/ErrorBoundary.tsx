import { Component, type ErrorInfo, type ReactNode } from "react";
import { Button } from "./Button";
import { Disclosure } from "./Disclosure";
import { EmptyState } from "./EmptyState";
import { Mono } from "./Mono";

export interface ErrorBoundaryProps {
  children: ReactNode;
  /** When this changes (another tab, another resource), a failed view is tried again. */
  resetKey?: string;
  /** Names the view in the message: "Rules". Default "This view". */
  view?: string;
  /** Called with the error, for logging. */
  onError?: (error: Error, info: ErrorInfo) => void;
}

interface State {
  error?: Error;
}

/**
 * Contains a view that crashed while rendering: it shows an EmptyState with
 * "Reload view" and the error under Technical details, and the rest of the
 * panel keeps working. Wrap each tab panel in one.
 */
export class ErrorBoundary extends Component<ErrorBoundaryProps, State> {
  override state: State = {};

  static getDerivedStateFromError(error: Error): State {
    return { error };
  }

  override componentDidCatch(error: Error, info: ErrorInfo) {
    this.props.onError?.(error, info);
  }

  override componentDidUpdate(previous: ErrorBoundaryProps) {
    if (previous.resetKey !== this.props.resetKey && this.state.error) this.setState({ error: undefined });
  }

  override render() {
    const { error } = this.state;
    if (!error) return this.props.children;
    return (
      <EmptyState
        title="View failed"
        icon="alert"
        action={
          <>
            <Button onClick={() => this.setState({ error: undefined })}>Reload view</Button>
            <Disclosure variant="inline" summary="Technical details">
              <Mono variant="block" label="Technical details">
                {error.message || String(error)}
              </Mono>
            </Disclosure>
          </>
        }
      >
        {this.props.view ?? "This view"} stopped with an error. The rest of the panel still works.
      </EmptyState>
    );
  }
}
