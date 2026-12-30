// Tells Nook what OpenCode is doing. Installed by hooks/install.py, which
// fills in the path to Nook; OpenCode loads it when it starts.
import { spawn } from "node:child_process"

const nook = "__NOOK__"

export const Nook = async ({ directory }) => {
  const parents = new Map() // helper session -> the session that started it
  const busy = new Set()

  const root = (id) => {
    while (parents.has(id)) id = parents.get(id)
    return id
  }

  const send = (flag, session, extra = {}) => {
    try {
      const child = spawn(nook, [flag, "opencode"], { stdio: ["pipe", "ignore", "ignore"] })
      child.on("error", () => {})
      child.stdin.on("error", () => {})
      child.stdin.end(JSON.stringify({ session_id: root(session), cwd: directory, ...extra }))
    } catch {}
  }

  return {
    event: async ({ event }) => {
      const info = event.properties ?? {}
      const id = info.sessionID
      switch (event.type) {
        case "session.created":
        case "session.updated":
          if (info.info?.parentID) parents.set(info.info.id, info.info.parentID)
          break
        case "session.status": {
          // Helpers come and go inside their parent's turn, which is what counts.
          if (parents.has(id)) break
          const working = info.status?.type !== "idle"
          if (working === busy.has(id)) break
          if (working) busy.add(id)
          else busy.delete(id)
          send(working ? "--clear" : "--done", id)
          break
        }
        case "permission.asked":
          send("--hook", id, { message: "Needs your permission" })
          break
        case "question.asked":
          send("--hook", id, { message: "Has a question for you" })
          break
        case "permission.replied":
        case "question.replied":
        case "question.rejected":
          send("--clear", id)
          break
      }
    },
  }
}
