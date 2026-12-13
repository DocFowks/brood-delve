local T = require("lib.t")
local Scheduler = require("scripts.core.scheduler")

T.suite("scheduler")

T.it("runs jobs FIFO within the budget", function()
  local q, log = Scheduler.new_queue(), {}
  for i = 1, 5 do Scheduler.push(q, { kind = "note", n = i }) end
  local handlers = { note = function(job) log[#log + 1] = job.n; return true, 1 end }
  local used = Scheduler.run(q, handlers, 3)
  T.eq(used, 3); T.same(log, { 1, 2, 3 }); T.eq(Scheduler.size(q), 2)
  Scheduler.run(q, handlers, 10)
  T.same(log, { 1, 2, 3, 4, 5 }); T.eq(Scheduler.size(q), 0)
end)

T.it("incremental jobs keep their place until done", function()
  local q = Scheduler.new_queue()
  Scheduler.push(q, { kind = "scan", left = 7 })
  Scheduler.push(q, { kind = "scan", left = 1 })
  local handlers = { scan = function(job, budget)
    local n = math.min(budget, job.left)
    job.left = job.left - n
    return job.left == 0, n
  end }
  Scheduler.run(q, handlers, 5)
  T.eq(Scheduler.size(q), 2)
  Scheduler.run(q, handlers, 5)
  T.eq(Scheduler.size(q), 0)
end)

T.it("a failing or unknown job is logged and dropped, the queue continues", function()
  local q, errors, ran = Scheduler.new_queue(), {}, 0
  Scheduler.push(q, { kind = "boom" })
  Scheduler.push(q, { kind = "missing" })
  Scheduler.push(q, { kind = "ok" })
  local handlers = {
    boom = function() error("kaboom") end,
    ok = function() ran = ran + 1; return true, 1 end,
  }
  Scheduler.run(q, handlers, 10, function(msg) errors[#errors + 1] = msg end)
  T.eq(ran, 1); T.eq(#errors, 2); T.eq(Scheduler.size(q), 0)
  T.truthy(errors[1]:find("kaboom"), errors[1])
  T.truthy(errors[2]:find("missing"), errors[2])
end)

T.it("queue is a plain table (storage-safe) and compacts", function()
  local q = Scheduler.new_queue()
  T.eq(getmetatable(q), nil)
  for i = 1, 3000 do Scheduler.push(q, { kind = "x", n = i }) end
  Scheduler.run(q, { x = function() return true, 1 end }, 2999)
  T.eq(Scheduler.size(q), 1)
  local count = 0
  for _ in pairs(q.items) do count = count + 1 end
  T.eq(count, 1)
end)

T.it("a handler using zero cost cannot loop forever", function()
  local q, calls = Scheduler.new_queue(), 0
  Scheduler.push(q, { kind = "lazy" })
  Scheduler.run(q, { lazy = function() calls = calls + 1; return false, 0 end }, 5)
  T.eq(calls, 5)
end)
