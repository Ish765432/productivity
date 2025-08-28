import React, { useEffect, useMemo, useRef, useState } from "react";
import { motion, AnimatePresence } from "framer-motion";
import {
  BarChart,
  Bar,
  XAxis,
  YAxis,
  Tooltip,
  ResponsiveContainer,
  Legend,
} from "recharts";

// ---- Utility helpers ----
const pad = (n) => (n < 10 ? `0${n}` : `${n}`);
const msToHMS = (ms) => {
  const totalSeconds = Math.max(0, Math.floor(ms / 1000));
  const h = Math.floor(totalSeconds / 3600);
  const m = Math.floor((totalSeconds % 3600) / 60);
  const s = totalSeconds % 60;
  return `${pad(h)}:${pad(m)}:${pad(s)}`;
};
const todayKey = (d = new Date()) => d.toISOString().slice(0, 10);
const startOfDay = (d) => new Date(d.getFullYear(), d.getMonth(), d.getDate());
const endOfDay = (d) => new Date(d.getFullYear(), d.getMonth(), d.getDate(), 23, 59, 59, 999);
const clamp = (v, min, max) => Math.min(max, Math.max(min, v));

// Intersect an interval [a1,a2] with [b1,b2] in ms
function intersectDuration(a1, a2, b1, b2) {
  const start = Math.max(a1, b1);
  const end = Math.min(a2, b2);
  return Math.max(0, end - start);
}

// ---- Local storage keys ----
const STORAGE_KEY = "productivity-tracker.entries.v1";
const PREFS_KEY = "productivity-tracker.prefs.v1";

// ---- Main App ----
export default function App() {
  const [entries, setEntries] = useState(() => {
    try {
      const raw = localStorage.getItem(STORAGE_KEY);
      return raw ? JSON.parse(raw) : [];
    } catch {
      return [];
    }
  });
  const [prefs, setPrefs] = useState(() => {
    try {
      const raw = localStorage.getItem(PREFS_KEY);
      return raw ? JSON.parse(raw) : { targetMinutes: 240 };
    } catch {
      return { targetMinutes: 240 };
    }
  });

  // Active timer state
  const [isRunning, setIsRunning] = useState(false);
  const [activeStart, setActiveStart] = useState(null);
  const [activeLabel, setActiveLabel] = useState("Focus");
  const [activeType, setActiveType] = useState("productive"); // productive | neutral | break
  const tickRef = useRef(null);
  const [, forceTick] = useState(0);

  useEffect(() => {
    localStorage.setItem(STORAGE_KEY, JSON.stringify(entries));
  }, [entries]);

  useEffect(() => {
    localStorage.setItem(PREFS_KEY, JSON.stringify(prefs));
  }, [prefs]);

  useEffect(() => {
    if (isRunning) {
      tickRef.current = setInterval(() => forceTick((x) => x + 1), 1000);
    } else if (tickRef.current) {
      clearInterval(tickRef.current);
    }
    return () => tickRef.current && clearInterval(tickRef.current);
  }, [isRunning]);

  // Derived values
  const now = new Date();
  const activeMs = isRunning && activeStart ? now - new Date(activeStart) : 0;

  // Compute totals for a given day
  const dayTotals = (dateObj) => {
    const a = +startOfDay(dateObj);
    const b = +endOfDay(dateObj);
    let totals = { productive: 0, neutral: 0, break: 0 };
    for (const e of entries) {
      const s = +new Date(e.start);
      const eend = +new Date(e.end || now);
      const dur = intersectDuration(s, eend, a, b);
      if (dur > 0 && (e.type in totals)) totals[e.type] += dur;
    }
    // Include active timer
    if (isRunning && activeStart) {
      const s = +new Date(activeStart);
      const dur = intersectDuration(s, +now, a, b);
      if (dur > 0) totals[activeType] += dur;
    }
    return totals;
  };

  const todayTotals = dayTotals(new Date());
  const targetMs = (prefs.targetMinutes || 0) * 60 * 1000;
  const progressPct = targetMs ? clamp((todayTotals.productive / targetMs) * 100, 0, 100) : 0;

  // Last 7 days chart data
  const chartData = useMemo(() => {
    const arr = [];
    for (let i = 6; i >= 0; i--) {
      const d = new Date();
      d.setDate(d.getDate() - i);
      const t = dayTotals(d);
      arr.push({
        name: d.toLocaleDateString(undefined, { weekday: "short" }),
        productive: Math.round(t.productive / (60 * 1000)),
        neutral: Math.round(t.neutral / (60 * 1000)),
        break: Math.round(t.break / (60 * 1000)),
      });
    }
    return arr;
  }, [entries, isRunning, activeStart, activeType]);

  // Actions
  const startTimer = () => {
    if (isRunning) return;
    setActiveStart(new Date().toISOString());
    setIsRunning(true);
  };

  const stopTimer = () => {
    if (!isRunning || !activeStart) return;
    const end = new Date().toISOString();
    const newEntry = {
      id: crypto.randomUUID(),
      start: activeStart,
      end,
      label: activeLabel || "Focus",
      type: activeType,
    };
    setEntries((prev) => [newEntry, ...prev]);
    setIsRunning(false);
    setActiveStart(null);
  };

  const resetTimer = () => {
    setIsRunning(false);
    setActiveStart(null);
  };

  const removeEntry = (id) => setEntries((prev) => prev.filter((e) => e.id !== id));

  const addManualEntry = (entry) => setEntries((prev) => [entry, ...prev]);

  const exportCSV = () => {
    const header = ["id", "start", "end", "label", "type", "minutes"]; 
    const rows = entries.map((e) => {
      const ms = +new Date(e.end) - +new Date(e.start);
      return [e.id, e.start, e.end, e.label, e.type, Math.round(ms / 60000)];
    });
    const csv = [header.join(","), ...rows.map((r) => r.join(","))].join("\n");
    const blob = new Blob([csv], { type: "text/csv;charset=utf-8;" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = `time-tracker-${todayKey()}.csv`;
    a.click();
    URL.revokeObjectURL(url);
  };

  // Quick-add manual modal
  const [showManual, setShowManual] = useState(false);
  const [manual, setManual] = useState({
    start: "",
    end: "",
    label: "Focus",
    type: "productive",
  });

  const saveManual = () => {
    if (!manual.start || !manual.end) return;
    const start = new Date(manual.start);
    const end = new Date(manual.end);
    if (isNaN(+start) || isNaN(+end) || end <= start) return;
    addManualEntry({
      id: crypto.randomUUID(),
      start: start.toISOString(),
      end: end.toISOString(),
      label: manual.label || "Manual",
      type: manual.type,
    });
    setShowManual(false);
    setManual({ start: "", end: "", label: "Focus", type: "productive" });
  };

  return (
    <div className="min-h-screen bg-gray-50 text-gray-900">
      <div className="max-w-5xl mx-auto p-6">
        {/* Header */}
        <header className="flex flex-col sm:flex-row sm:items-end sm:justify-between gap-4">
          <div>
            <h1 className="text-3xl font-semibold tracking-tight">Productivity Time Tracker</h1>
            <p className="text-gray-600">Track your focused time, breaks, and everything in between. Stored locally.</p>
          </div>
          <div className="flex items-center gap-3">
            <button onClick={exportCSV} className="px-4 py-2 rounded-2xl shadow bg-white hover:bg-gray-100 border">Export CSV</button>
            <button onClick={() => setShowManual(true)} className="px-4 py-2 rounded-2xl shadow bg-white hover:bg-gray-100 border">Add Manual</button>
          </div>
        </header>

        {/* Today card */}
        <div className="grid md:grid-cols-2 gap-6 mt-6">
          <motion.div layout className="p-6 rounded-2xl bg-white shadow-sm border">
            <div className="flex items-center justify-between">
              <div>
                <h2 className="text-xl font-medium">Today — {new Date().toLocaleDateString(undefined, { weekday: 'long', month: 'short', day: 'numeric' })}</h2>
                <p className="text-sm text-gray-600">Target: {prefs.targetMinutes} min productive</p>
              </div>
              <div className="text-right">
                <p className="text-sm text-gray-600">Progress</p>
                <p className="font-semibold">{Math.round(progressPct)}%</p>
              </div>
            </div>

            <div className="mt-4 h-3 rounded-full bg-gray-100 overflow-hidden">
              <motion.div
                className="h-3 bg-gray-900"
                initial={{ width: 0 }}
                animate={{ width: `${progressPct}%` }}
                transition={{ type: "spring", stiffness: 90, damping: 16 }}
              />
            </div>

            <div className="grid grid-cols-3 gap-3 mt-6 text-center">
              <Stat label="Productive" value={msToHMS(todayTotals.productive)} sub="hh:mm:ss" />
              <Stat label="Neutral" value={msToHMS(todayTotals.neutral)} sub="hh:mm:ss" />
              <Stat label="Break" value={msToHMS(todayTotals.break)} sub="hh:mm:ss" />
            </div>
          </motion.div>

          {/* Timer */}
          <motion.div layout className="p-6 rounded-2xl bg-white shadow-sm border flex flex-col">
            <div className="flex items-center justify-between">
              <h2 className="text-xl font-medium">Live Timer</h2>
              <select
                className="px-3 py-2 rounded-xl border bg-white"
                value={activeType}
                onChange={(e) => setActiveType(e.target.value)}
              >
                <option value="productive">Productive</option>
                <option value="neutral">Neutral</option>
                <option value="break">Break</option>
              </select>
            </div>

            <input
              className="mt-3 w-full px-4 py-3 rounded-2xl border bg-gray-50 focus:bg-white outline-none"
              placeholder="Label (e.g., Deep Work, Email, Meeting)"
              value={activeLabel}
              onChange={(e) => setActiveLabel(e.target.value)}
            />

            <div className="flex-1 flex items-center justify-center">
              <motion.div
                key={isRunning ? "running" : "stopped"}
                className="text-5xl font-semibold tabular-nums"
                initial={{ opacity: 0, y: 8 }}
                animate={{ opacity: 1, y: 0 }}
              >
                {msToHMS(activeMs)}
              </motion.div>
            </div>

            <div className="flex items-center gap-3">
              {!isRunning ? (
                <button onClick={startTimer} className="px-4 py-3 rounded-2xl bg-gray-900 text-white hover:opacity-90 w-full">Start</button>
              ) : (
                <button onClick={stopTimer} className="px-4 py-3 rounded-2xl bg-gray-900 text-white hover:opacity-90 w-full">Stop & Save</button>
              )}
              <button onClick={resetTimer} className="px-4 py-3 rounded-2xl bg-white border hover:bg-gray-100">Reset</button>
            </div>

            <div className="mt-3 text-sm text-gray-600">Tip: switch type to "Break" when you step away to keep your day balanced.</div>
          </motion.div>
        </div>

        {/* Chart */}
        <section className="mt-6 p-6 rounded-2xl bg-white shadow-sm border">
          <div className="flex items-center justify-between">
            <h2 className="text-xl font-medium">Last 7 Days (minutes)</h2>
            <div className="flex items-center gap-3">
              <label className="text-sm text-gray-600">Daily target (min)</label>
              <input
                type="number"
                min={0}
                className="w-24 px-3 py-2 rounded-xl border"
                value={prefs.targetMinutes}
                onChange={(e) => setPrefs((p) => ({ ...p, targetMinutes: Number(e.target.value) }))}
              />
            </div>
          </div>
          <div className="h-64 mt-4">
            <ResponsiveContainer width="100%" height="100%">
              <BarChart data={chartData}>
                <XAxis dataKey="name" />
                <YAxis />
                <Tooltip />
                <Legend />
                <Bar dataKey="productive" stackId="a" />
                <Bar dataKey="neutral" stackId="a" />
                <Bar dataKey="break" stackId="a" />
              </BarChart>
            </ResponsiveContainer>
          </div>
        </section>

        {/* Log */}
        <section className="mt-6 p-6 rounded-2xl bg-white shadow-sm border">
          <h2 className="text-xl font-medium">Recent Sessions</h2>
          {entries.length === 0 && (
            <p className="text-gray-600 mt-2">No sessions yet. Start the timer or add a manual entry.</p>
          )}
          <ul className="mt-4 divide-y">
            {entries.map((e) => {
              const mins = Math.round((+new Date(e.end) - +new Date(e.start)) / 60000);
              return (
                <li key={e.id} className="py-3 flex items-center justify-between">
                  <div>
                    <p className="font-medium">{e.label} <span className="ml-2 px-2 py-0.5 rounded-full text-xs border capitalize">{e.type}</span></p>
                    <p className="text-sm text-gray-600">
                      {new Date(e.start).toLocaleString()} → {new Date(e.end).toLocaleString()} • {mins} min
                    </p>
                  </div>
                  <button onClick={() => removeEntry(e.id)} className="px-3 py-2 rounded-xl bg-white border hover:bg-gray-100">Delete</button>
                </li>
              );
            })}
          </ul>
        </section>
      </div>

      {/* Manual Entry Modal */}
      <AnimatePresence>
        {showManual && (
          <motion.div
            className="fixed inset-0 bg-black/30 flex items-center justify-center p-4"
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
          >
            <motion.div
              className="w-full max-w-lg rounded-2xl bg-white p-6 shadow-xl border"
              initial={{ scale: 0.95, opacity: 0 }}
              animate={{ scale: 1, opacity: 1 }}
              exit={{ scale: 0.95, opacity: 0 }}
            >
              <div className="flex items-center justify-between">
                <h3 className="text-lg font-medium">Add Manual Session</h3>
                <button onClick={() => setShowManual(false)} className="px-3 py-2 rounded-xl border">Close</button>
              </div>
              <div className="grid grid-cols-1 sm:grid-cols-2 gap-4 mt-4">
                <div>
                  <label className="text-sm text-gray-600">Start</label>
                  <input type="datetime-local" className="mt-1 w-full px-3 py-2 rounded-xl border" value={manual.start} onChange={(e) => setManual((m) => ({ ...m, start: e.target.value }))} />
                </div>
                <div>
                  <label className="text-sm text-gray-600">End</label>
                  <input type="datetime-local" className="mt-1 w-full px-3 py-2 rounded-xl border" value={manual.end} onChange={(e) => setManual((m) => ({ ...m, end: e.target.value }))} />
                </div>
                <div>
                  <label className="text-sm text-gray-600">Label</label>
                  <input className="mt-1 w-full px-3 py-2 rounded-xl border" value={manual.label} onChange={(e) => setManual((m) => ({ ...m, label: e.target.value }))} />
                </div>
                <div>
                  <label className="text-sm text-gray-600">Type</label>
                  <select className="mt-1 w-full px-3 py-2 rounded-xl border" value={manual.type} onChange={(e) => setManual((m) => ({ ...m, type: e.target.value }))}>
                    <option value="productive">Productive</option>
                    <option value="neutral">Neutral</option>
                    <option value="break">Break</option>
                  </select>
                </div>
              </div>
              <div className="flex justify-end gap-3 mt-6">
                <button onClick={() => setShowManual(false)} className="px-4 py-2 rounded-xl border">Cancel</button>
                <button onClick={saveManual} className="px-4 py-2 rounded-xl bg-gray-900 text-white">Save</button>
              </div>
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}

function Stat({ label, value, sub }) {
  return (
    <div className="p-4 rounded-2xl border bg-gray-50">
      <div className="text-sm text-gray-600">{label}</div>
      <div className="text-2xl font-semibold tabular-nums">{value}</div>
      {sub && <div className="text-xs text-gray-500">{sub}</div>}
    </div>
  );
}
