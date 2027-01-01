// What a place shows when it broke, or couldn't be read. The rest of the page goes on.
import { Component, type ReactNode } from "react";

export class Caught extends Component<{ children: ReactNode }, { broke: boolean }> {
  override state = { broke: false };

  static getDerivedStateFromError() {
    return { broke: true };
  }

  override render() {
    if (!this.state.broke) return this.props.children;
    return (
      <div className="broke" role="alert">
        <p className="verse">Something went wrong here.</p>
        <button type="button" className="button roomy" onClick={() => location.reload()}>
          Load the page again
        </button>
      </div>
    );
  }
}
