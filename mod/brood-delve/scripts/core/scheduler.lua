-- Budgeted FIFO job queue. The queue is a plain table (lives in `storage`); handlers are code,
-- looked up by job.kind at run time. handler(job, budget_left) -> done:boolean, cost:number.
local Scheduler = {}

function Scheduler.new_queue()
  return { head = 1, tail = 0, items = {} }
end

function Scheduler.push(q, job)
  if type(job) ~= "table" or type(job.kind) ~= "string" then
    error("[brood-delve] scheduler: job needs a string kind", 2)
  end
  q.tail = q.tail + 1
  q.items[q.tail] = job
end

function Scheduler.size(q)
  return q.tail - q.head + 1
end

local function pop(q)
  q.items[q.head] = nil
  q.head = q.head + 1
  if q.head > q.tail then q.head, q.tail = 1, 0 end
end

--- Runs jobs until `budget` units are spent. Each call to a handler costs at least 1 unit,
--- so a handler reporting 0 cannot stall the game. Returns the units used.
function Scheduler.run(q, handlers, budget, on_error)
  local used = 0
  while used < budget and q.head <= q.tail do
    local job = q.items[q.head]
    local handler = handlers[job.kind]
    if not handler then
      if on_error then on_error("scheduler: no handler for job kind '" .. job.kind .. "' (missing)") end
      pop(q)
    else
      local ok, done, cost = pcall(handler, job, budget - used)
      if not ok then
        if on_error then on_error("scheduler: job '" .. job.kind .. "' failed: " .. tostring(done)) end
        pop(q)
        used = used + 1
      else
        used = used + math.max(1, cost or 1)
        if done then pop(q) end
      end
    end
  end
  return used
end

return Scheduler
