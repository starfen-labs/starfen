// A part of the app that the page doesn't open with. Read ahead, it is drawn at once when the user goes
// there. React's own `lazy` keeps the sign that something comes for a third of a second even then.
import { useEffect, useState, type ComponentType, type ReactNode } from "react";

import { Turning } from "../design/Lights.tsx";

const comes = (
  <p className="page-waits">
    <Turning />
  </p>
);

export function ahead<Props extends object>(from: () => Promise<ComponentType<Props>>, meanwhile: ReactNode = comes) {
  let Part: ComponentType<Props> | undefined;
  const read = async () => void (Part = await from());

  function Ahead(props: Props) {
    const [, setIsThere] = useState(Part !== undefined);
    const [trouble, setTrouble] = useState<{ why: unknown }>();
    useEffect(() => {
      if (!Part) read().then(() => setIsThere(true), (why: unknown) => setTrouble({ why }));
    }, []);
    // `Caught`, which is around it, tells the user.
    if (trouble) throw trouble.why;
    return Part ? <Part {...props} /> : meanwhile;
  }
  return Object.assign(Ahead, { read });
}
