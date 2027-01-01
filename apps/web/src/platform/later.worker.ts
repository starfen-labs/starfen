// The clock that goes on while the page is behind others. It gives back the number of each wait once that is over.
addEventListener("message", ({ data: [id, after] }: MessageEvent<[number, number]>) => void setTimeout(() => postMessage(id), after));
