// AgentBridge plugin for opencode: pushes agent activity to the local
// AgentBridge daemon so the Pock Touch Bar widget can display it.
//
// Status-only: opencode has no wired permission hook, so Touch Bar
// permission approval is not supported for opencode yet.

import { readFile } from "node:fs/promises"
import { homedir } from "node:os"
import { request } from "node:http"

const throttleState = {}

async function post({agent, event, tool}) {
  const token = await readFile(homedir() + "/.agentbridge/token", "utf8").catch(() => "")
  if (!/^[a-f0-9]{64}$/.test(token.trim())) return
  const port = Number(process.env.AGENTBRIDGE_PORT || 3939)
  if (!Number.isInteger(port) || port < 1 || port > 65535) return
  const body = JSON.stringify({agent, event, tool, ts: Date.now() / 1000})
  await new Promise(resolve => {
    const req = request({
      hostname: "127.0.0.1", port, path: "/v1/event", method: "POST",
      agent: false, headers: {
        "Content-Type": "application/json", "Content-Length": Buffer.byteLength(body),
        Authorization: "Bearer " + token.trim(),
      },
    }, res => { res.resume(); resolve() })
    req.on("error", () => resolve())
    req.setTimeout(500, () => req.destroy())
    req.end(body)
  })
}

async function throttled(key, payload, ms = 1200) {
  const now = Date.now()
  if (throttleState[key] && now - throttleState[key] < ms) return
  throttleState[key] = now
  await post(payload)
}

export const AgentBridge = async () => {
  return {
    // OpenCode's documented generic event subscription is the stable path
    // across server versions. Direct lifecycle keys remain below for older
    // runtimes.
    event: async ({ event }) => {
      const type = event?.type
      const props = event?.properties ?? {}
      if (type === "session.status") {
        const status = props.status?.type
        if (status === "busy") post({ agent: "opencode", event: "thinking" })
        else if (status === "idle") post({ agent: "opencode", event: "ready" })
      } else if (type === "session.idle") {
        post({ agent: "opencode", event: "ready" })
      } else if (type === "session.created") {
        post({ agent: "opencode", event: "session_start" })
      } else if (type === "session.error") {
        post({ agent: "opencode", event: "stop" })
      } else if (type === "file.edited") {
        post({ agent: "opencode", event: "tool_start", tool: "edit" })
      } else if (type === "command.executed") {
        post({ agent: "opencode", event: "tool_start", tool: "bash" })
      } else if (type === "message.part.updated") {
        const part = props.part
        if (part?.type === "text") {
          if (props.delta || !part.time?.completed) post({ agent: "opencode", event: "answering" })
          else post({ agent: "opencode", event: "answer_done" })
        } else if (part?.type === "reasoning") {
          post({ agent: "opencode", event: "thinking" })
        }
      }
    },
    "session.created": async () => {
      await post({ agent: "opencode", event: "session_start" })
    },
    "session.idle": async () => {
      await post({ agent: "opencode", event: "ready" })
    },
    "session.error": async () => {
      await post({ agent: "opencode", event: "stop" })
    },
    "tool.execute.before": async (input) => {
      await post({
        agent: "opencode",
        event: "tool_start",
        tool: input?.tool ?? "tool",
      })
    },
    "tool.execute.after": async () => {
      await post({ agent: "opencode", event: "thinking" })
    },
    "message.part.updated": async (input, output) => {
      const part = output?.part ?? input?.part
      if (!part) return
      if (part.type === "text" && !part.done) {
        await throttled("answering", { agent: "opencode", event: "answering" })
      } else if (part.type === "text" && part.done) {
        await throttled("answer-done", { agent: "opencode", event: "answer_done" }, 3000)
      } else if (part.type === "reasoning") {
        await throttled("thinking", { agent: "opencode", event: "thinking" })
      }
    },
  }
}
