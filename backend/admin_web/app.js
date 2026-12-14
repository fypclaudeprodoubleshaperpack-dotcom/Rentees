/* RentEase web admin dashboard (React 18 + htm, no build step).
 *
 * Uses the FastAPI admin API (/api/admin/...) with JWT login. Pages:
 * dashboard, users, listings, bookings, payments, reports, disputes,
 * categories and prohibited items, settings and the audit log
 * (documentation 1.3.1, UC-21 to UC-25).
 */
(function () {
  "use strict";
  const { useState, useEffect, useCallback } = React;
  const html = htm.bind(React.createElement);

  // ------------------------------------------------------------------ API

  const API = (new URLSearchParams(location.search).get("api") || "/api/").replace(/\/?$/, "/");
  const store = {
    get access() { return localStorage.getItem("re_access"); },
    get refresh() { return localStorage.getItem("re_refresh"); },
    save(a, r) { localStorage.setItem("re_access", a); if (r) localStorage.setItem("re_refresh", r); },
    clear() { localStorage.removeItem("re_access"); localStorage.removeItem("re_refresh"); },
  };
  let onLoggedOut = () => {};

  function errorText(body, status) {
    if (!body) return `Request failed (${status}).`;
    if (typeof body.detail === "string") return body.detail;
    const parts = [];
    for (const [k, v] of Object.entries(body)) {
      const msg = Array.isArray(v) ? v.join(" ") : typeof v === "string" ? v : JSON.stringify(v);
      parts.push(k === "non_field_errors" || k === "detail" ? msg : `${k.replace(/_/g, " ")}: ${msg}`);
    }
    return parts.join(" ") || `Request failed (${status}).`;
  }

  async function refreshAccess() {
    if (!store.refresh) return false;
    const r = await fetch(API + "auth/token/refresh/", {
      method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ refresh: store.refresh }),
    });
    if (!r.ok) return false;
    const j = await r.json();
    store.save(j.access, j.refresh);
    return true;
  }

  async function api(path, { method = "GET", body, query } = {}) {
    let url = API + path;
    if (query) {
      const q = new URLSearchParams();
      for (const [k, v] of Object.entries(query)) if (v !== undefined && v !== null && v !== "") q.set(k, v);
      if ([...q].length) url += "?" + q;
    }
    const send = () => fetch(url, {
      method,
      headers: {
        ...(body !== undefined ? { "Content-Type": "application/json" } : {}),
        ...(store.access ? { Authorization: "Bearer " + store.access } : {}),
      },
      body: body !== undefined ? JSON.stringify(body) : undefined,
    });
    let r = await send();
    if (r.status === 401 && store.refresh && await refreshAccess()) r = await send();
    if (r.status === 401) { store.clear(); onLoggedOut(); throw new Error("Your session ended. Please log in again."); }
    if (r.status === 204 || r.status === 205) return null;
    const j = await r.json().catch(() => null);
    if (!r.ok) throw new Error(errorText(j, r.status));
    return j;
  }

  // ------------------------------------------------------------------ helpers

  const money = (v) => v === null || v === undefined || v === "" ? "—"
    : "PKR " + Number(v).toLocaleString("en-PK", { maximumFractionDigits: 2 });
  const dt = (v) => v ? new Date(v).toLocaleString("en-GB", { day: "numeric", month: "short", year: "numeric",
    hour: "numeric", minute: "2-digit" }) : "—";
  const day = (v) => v ? new Date(v).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" }) : "—";
  const human = (s) => s ? String(s).replace(/_/g, " ").replace(/^./, (c) => c.toUpperCase()) : "";
  const num = (v) => Number(v || 0).toLocaleString();

  const TONES = {
    active: "green", completed: "green", succeeded: "green", resolved: "green", action_taken: "green", confirmed: "blue",
    pending_review: "amber", requested: "amber", approved: "amber", open: "amber", pending: "amber", under_review: "blue",
    returned: "violet", disputed: "red", rejected: "red", suspended: "red", failed: "red", deleted: "grey",
    paused: "grey", draft: "grey", cancelled: "grey", expired: "grey", dismissed: "grey",
  };
  const Pill = ({ value, label }) => html`<span className=${"pill " + (TONES[value] || "grey")}>${label || human(value)}</span>`;

  /** Load data; returns [data, error, reload, setData]. */
  function useLoad(fn, deps) {
    const [state, setState] = useState({ data: null, error: null });
    const load = useCallback(() => {
      setState((s) => ({ data: s.data, error: null }));
      fn().then((data) => setState({ data, error: null }), (e) => setState({ data: null, error: e.message }));
    }, deps); // eslint-disable-line
    useEffect(load, [load]);
    return [state.data, state.error, load];
  }

  let toastTimer;
  function useToast() {
    const [msg, setMsg] = useState("");
    const show = (m) => { setMsg(m); clearTimeout(toastTimer); toastTimer = setTimeout(() => setMsg(""), 3200); };
    return [msg, show];
  }

  function Modal({ title, subtitle, onClose, children }) {
    return html`<div className="backdrop" onClick=${(e) => e.target === e.currentTarget && onClose()}>
      <div className="modal">
        <button className="btn small close" onClick=${onClose}>Close</button>
        <h3>${title}</h3>
        ${subtitle && html`<div className="sub">${subtitle}</div>`}
        ${children}
      </div>
    </div>`;
  }

  /** A modal asking for text (a reason or a note). */
  function Ask({ ask, onDone }) {
    const [value, setValue] = useState("");
    const [extra, setExtra] = useState(ask.choices ? ask.choices[0][0] : "");
    const [busy, setBusy] = useState(false);
    const [error, setError] = useState("");
    const ok = async () => {
      if (ask.required && !value.trim()) { setError("Please fill this in."); return; }
      setBusy(true);
      try { await ask.run(value.trim(), extra); onDone(true); } catch (e) { setError(e.message); setBusy(false); }
    };
    return html`<${Modal} title=${ask.title} subtitle=${ask.message} onClose=${() => onDone(false)}>
      <div className="section">
        ${error && html`<div className="error">${error}</div>`}
        ${ask.choices && html`<div className="form-row"><label>${ask.choiceLabel}</label>
          <select className="input" value=${extra} onChange=${(e) => setExtra(e.target.value)}>
            ${ask.choices.map(([v, l]) => html`<option key=${v} value=${v}>${l}</option>`)}
          </select></div>`}
        ${ask.label && html`<div className="form-row"><label>${ask.label}</label>
          <textarea className="input" rows="3" autoFocus value=${value} onChange=${(e) => setValue(e.target.value)} /></div>`}
        <div className="actions">
          <button className="btn" onClick=${() => onDone(false)}>Cancel</button>
          <button className=${"btn " + (ask.danger ? "danger" : "primary")} disabled=${busy} onClick=${ok}>${ask.ok || "OK"}</button>
        </div>
      </div>
    <//>`;
  }

  function Pager({ page, data, setPage }) {
    if (!data || (!data.next && !data.previous)) return data ? html`<div className="pager"><span>${data.count} total</span></div>` : null;
    return html`<div className="pager">
      <span>${data.count} total · page ${page}</span>
      <span>
        <button className="btn small" disabled=${!data.previous} onClick=${() => setPage(page - 1)}>Previous</button>${" "}
        <button className="btn small" disabled=${!data.next} onClick=${() => setPage(page + 1)}>Next</button>
      </span>
    </div>`;
  }

  function Head({ title, text, children }) {
    return html`<div className="head"><div><h2>${title}</h2>${text && html`<p>${text}</p>`}</div>
      <div className="tools">${children}</div></div>`;
  }

  function Search({ value, onChange, placeholder }) {
    const [v, setV] = useState(value);
    useEffect(() => { const t = setTimeout(() => v !== value && onChange(v), 400); return () => clearTimeout(t); }, [v]);
    return html`<input className="input" placeholder=${placeholder || "Search…"} value=${v} onChange=${(e) => setV(e.target.value)} />`;
  }

  function Select({ value, onChange, options }) {
    return html`<select className="input" value=${value} onChange=${(e) => onChange(e.target.value)}>
      ${options.map(([v, l]) => html`<option key=${v} value=${v}>${l}</option>`)}
    </select>`;
  }

  const Loading = () => html`<div className="empty">Loading…</div>`;
  const Err = ({ error, retry }) => html`<div className="error">${error} ${retry && html`<button className="btn small" onClick=${retry}>Retry</button>`}</div>`;

  // ------------------------------------------------------------------ pages

  function Dashboard({ go }) {
    const [s, error, reload] = useLoad(() => api("admin/stats/"), []);
    if (error) return html`<${Err} error=${error} retry=${reload} />`;
    if (!s) return html`<${Loading} />`;
    const bookingTotal = Object.values(s.bookings).reduce((a, b) => a + b, 0);
    const maxB = Math.max(1, ...Object.values(s.bookings));
    const maxL = Math.max(1, ...Object.values(s.listings));
    const kpi = (label, value, note, icon, color, page) => html`<div className="card kpi" style=${{ cursor: page ? "pointer" : "default" }}
        onClick=${() => page && go(page)}>
      <div className="dot" style=${{ background: color + "22", color }}>${icon}</div>
      <div className="label">${label}</div><div className="value">${value}</div><div className="note">${note}</div></div>`;
    return html`<div>
      <${Head} title="Dashboard" text="Platform activity at a glance." >
        <button className="btn" onClick=${reload}>Refresh</button>
      <//>
      <div className="grid kpis">
        ${kpi("Active users", num(s.users.active), `${s.new_users_7d} joined this week`, "👥", "#3b82f6", "users")}
        ${kpi("Active listings", num(s.listings.active), `${s.listings.pending_review} waiting for review`, "🧰", "#12a37a", "listings")}
        ${kpi("Bookings", num(bookingTotal), `${s.new_bookings_7d} new this week`, "📅", "#8b5cf6", "bookings")}
        ${kpi("Payments (sandbox)", money(s.payments_total), `Refunds ${money(s.refunds_total)}`, "💳", "#0e7a5b", "payments")}
        ${kpi("Service fees", money(s.service_fees_total), `Owner earnings ${money(s.owner_earnings_total)}`, "📈", "#f5a524")}
        ${kpi("Open reports", num(s.open_reports), "Listings and users reported", "🚩", "#e5484d", "reports")}
        ${kpi("Open disputes", num(s.open_disputes), "Deposit decisions to make", "⚖️", "#f28c38", "disputes")}
      </div>
      <div className="grid two">
        <div className="card"><h3>Bookings by status</h3><div className="bars">
          ${Object.entries(s.bookings).map(([k, v]) => html`<div className="bar" key=${k}><span>${human(k)}</span>
            <div className="track"><div className="fill" style=${{ width: (v / maxB * 100) + "%" }}></div></div><b>${v}</b></div>`)}
        </div></div>
        <div className="card"><h3>Listings by status</h3><div className="bars">
          ${Object.entries(s.listings).map(([k, v]) => html`<div className="bar" key=${k}><span>${human(k)}</span>
            <div className="track"><div className="fill" style=${{ width: (v / maxL * 100) + "%", background: "#8b5cf6" }}></div></div><b>${v}</b></div>`)}
        </div>
        ${s.top_categories && s.top_categories.length > 0 && html`<h3 style=${{ marginTop: 20 }}>Most booked categories</h3>
          <div className="bars">${s.top_categories.map((c) => html`<div className="bar" key=${c.category__name}>
            <span>${c.category__name}</span><div className="track"><div className="fill" style=${{ width: "100%", background: "#f5a524" }}></div></div><b>${c.n}</b></div>`)}</div>`}
        </div>
      </div>
    </div>`;
  }

  function Users({ toast }) {
    const [search, setSearch] = useState("");
    const [status, setStatus] = useState("");
    const [page, setPage] = useState(1);
    const [ask, setAsk] = useState(null);
    const [data, error, reload] = useLoad(() => api("admin/users/", { query: { search, status, page } }), [search, status, page]);
    const suspend = (u) => setAsk({
      title: `Suspend ${u.full_name}?`, message: "They are logged out and cannot log in until reactivated.",
      label: "Reason", required: true, ok: "Suspend", danger: true,
      run: (reason) => api(`admin/users/${u.id}/suspend/`, { method: "POST", body: { reason } }).then(() => toast("User suspended.")),
    });
    const reactivate = async (u) => {
      try { await api(`admin/users/${u.id}/reactivate/`, { method: "POST" }); toast("User reactivated."); reload(); }
      catch (e) { toast(e.message); }
    };
    return html`<div>
      <${Head} title="Users" text="Owners and renters, and admin accounts.">
        <${Search} value=${search} onChange=${(v) => { setSearch(v); setPage(1); }} placeholder="Name, email or phone" />
        <${Select} value=${status} onChange=${(v) => { setStatus(v); setPage(1); }}
          options=${[["", "All statuses"], ["active", "Active"], ["suspended", "Suspended"], ["deleted", "Deleted"]]} />
      <//>
      ${error && html`<${Err} error=${error} retry=${reload} />`}
      <div className="card table-card">
        ${!data ? html`<${Loading} />` : data.results.length === 0 ? html`<div className="empty">No users found.</div>` : html`<table>
          <thead><tr><th>Name</th><th>Phone</th><th>Role</th><th>Listings</th><th>Bookings</th><th>Rating</th><th>Joined</th><th>Status</th><th></th></tr></thead>
          <tbody>${data.results.map((u) => html`<tr key=${u.id}>
            <td><b>${u.full_name}</b><div className="sub">${u.email}</div></td>
            <td>${u.phone}</td><td>${u.role === "admin" ? "Admin" : "Owner & renter"}</td>
            <td>${u.listing_count ?? "—"}</td><td>${u.booking_count ?? "—"}</td>
            <td>${u.avg_rating ? `★ ${Number(u.avg_rating).toFixed(1)} (${u.review_count})` : "New"}</td>
            <td>${day(u.date_joined)}</td><td><${Pill} value=${u.status} /></td>
            <td><div className="row-actions">${u.role !== "admin" && (u.status === "active"
              ? html`<button className="btn small danger" onClick=${() => suspend(u)}>Suspend</button>`
              : u.status === "suspended" ? html`<button className="btn small" onClick=${() => reactivate(u)}>Reactivate</button>` : null)}</div></td>
          </tr>`)}</tbody></table>`}
        <${Pager} page=${page} data=${data} setPage=${setPage} />
      </div>
      ${ask && html`<${Ask} ask=${ask} onDone=${(ok) => { setAsk(null); if (ok) reload(); }} />`}
    </div>`;
  }

  function ListingModal({ id, onClose, onChanged, toast }) {
    const [l, error] = useLoad(() => api(`admin/listings/${id}/`), [id]);
    const [ask, setAsk] = useState(null);
    const approve = async () => {
      try { await api(`admin/listings/${id}/approve/`, { method: "POST" }); toast("Listing approved and live."); onChanged(); }
      catch (e) { toast(e.message); }
    };
    const withReason = (kind) => setAsk({
      title: kind === "reject" ? "Reject this listing?" : "Remove this listing?",
      message: kind === "reject" ? "The owner sees the reason and can fix the listing." : "The listing is taken down for everyone.",
      label: "Reason", required: true, ok: kind === "reject" ? "Reject" : "Remove", danger: true,
      run: (reason) => api(`admin/listings/${id}/${kind}/`, { method: "POST", body: { reason } })
        .then(() => toast(kind === "reject" ? "Listing rejected." : "Listing removed.")),
    });
    return html`<${Modal} title=${l ? l.title : "Listing"} subtitle=${l && `${l.category_name} · ${l.owner?.full_name} (${l.owner_email})`} onClose=${onClose}>
      ${error && html`<${Err} error=${error} />`}
      ${!l ? html`<${Loading} />` : html`<div>
        <div style=${{ marginTop: 10 }}><${Pill} value=${l.status} /></div>
        ${l.images.length > 0 && html`<div className="gallery">${l.images.map((im) => html`<img key=${im.id} src=${im.image} alt="" />`)}</div>`}
        <p>${l.description}</p>
        <div className="facts">
          <div><span>Hourly rate</span><b>${money(l.hourly_rate)}</b></div>
          <div><span>Daily rate</span><b>${money(l.daily_rate)}</b></div>
          <div><span>Deposit</span><b>${money(l.deposit)}</b></div>
          <div><span>Condition</span><b>${human(l.condition)}</b></div>
          <div><span>Area</span><b>${l.area_text}</b></div>
          <div><span>Pickup address</span><b>${l.pickup_address || "—"}</b></div>
          <div><span>Available from</span><b>${day(l.available_from)}</b></div>
          <div><span>Views</span><b>${l.view_count}</b></div>
        </div>
        ${l.flagged_keywords && html`<div className="error">Flagged words: ${l.flagged_keywords}</div>`}
        ${l.reject_reason && html`<div className="error">Reason given: ${l.reject_reason}</div>`}
        <div className="actions">
          ${l.status === "pending_review" && html`<button className="btn danger" onClick=${() => withReason("reject")}>Reject</button>
            <button className="btn primary" onClick=${approve}>Approve</button>`}
          ${["active", "paused"].includes(l.status) && html`<button className="btn danger" onClick=${() => withReason("remove")}>Remove listing</button>`}
        </div>
      </div>`}
      ${ask && html`<${Ask} ask=${ask} onDone=${(ok) => { setAsk(null); if (ok) onChanged(); }} />`}
    <//>`;
  }

  function Listings({ toast }) {
    const [search, setSearch] = useState("");
    const [status, setStatus] = useState("pending_review");
    const [page, setPage] = useState(1);
    const [open, setOpen] = useState(null);
    const [data, error, reload] = useLoad(() => api("admin/listings/", { query: { search, status, page } }), [search, status, page]);
    return html`<div>
      <${Head} title="Listings" text="Review new items and take down unsafe ones.">
        <${Search} value=${search} onChange=${(v) => { setSearch(v); setPage(1); }} placeholder="Title or owner" />
        <${Select} value=${status} onChange=${(v) => { setStatus(v); setPage(1); }} options=${[["pending_review", "Pending review"],
          ["active", "Active"], ["paused", "Paused"], ["rejected", "Rejected"], ["draft", "Draft"], ["deleted", "Removed"], ["", "All"]]} />
      <//>
      ${error && html`<${Err} error=${error} retry=${reload} />`}
      <div className="card table-card">
        ${!data ? html`<${Loading} />` : data.results.length === 0 ? html`<div className="empty">No listings here.</div>` : html`<table>
          <thead><tr><th></th><th>Item</th><th>Owner</th><th>Rates</th><th>Deposit</th><th>Created</th><th>Status</th></tr></thead>
          <tbody>${data.results.map((l) => html`<tr key=${l.id} className="click" onClick=${() => setOpen(l.id)}>
            <td>${l.cover ? html`<img className="thumb" src=${l.cover} alt="" />` : html`<div className="thumb"></div>`}</td>
            <td><b>${l.title}</b><div className="sub">${l.category_name} · ${l.area_text}</div></td>
            <td>${l.owner?.full_name}<div className="sub">${l.owner_email || ""}</div></td>
            <td className="money">${money(l.hourly_rate)}/h<div className="sub">${money(l.daily_rate)}/day</div></td>
            <td className="money">${money(l.deposit)}</td><td>${day(l.created_at)}</td><td><${Pill} value=${l.status} /></td>
          </tr>`)}</tbody></table>`}
        <${Pager} page=${page} data=${data} setPage=${setPage} />
      </div>
      ${open && html`<${ListingModal} id=${open} toast=${toast} onClose=${() => setOpen(null)} onChanged=${() => { setOpen(null); reload(); }} />`}
    </div>`;
  }

  function BookingModal({ id, onClose }) {
    const [b, error] = useLoad(() => api(`admin/bookings/${id}/`), [id]);
    return html`<${Modal} title=${b ? `${b.reference} · ${b.listing.title}` : "Booking"} subtitle=${b && `${b.renter.full_name} rents from ${b.owner.full_name}`} onClose=${onClose}>
      ${error && html`<${Err} error=${error} />`}
      ${!b ? html`<${Loading} />` : html`<div>
        <div style=${{ marginTop: 10 }}><${Pill} value=${b.status} label=${b.status_label} />${b.is_late && html` <${Pill} value="disputed" label="Late return" />`}</div>
        <div className="facts">
          <div><span>Pickup</span><b>${dt(b.start_time)}</b></div>
          <div><span>Return</span><b>${dt(b.end_time)}</b></div>
          <div><span>Duration</span><b>${b.days} days ${b.hours} hours</b></div>
          <div><span>Rental fee</span><b>${money(b.rental_fee)}</b></div>
          <div><span>Service fee</span><b>${money(b.service_fee)}</b></div>
          <div><span>Deposit</span><b>${money(b.deposit)}</b></div>
          <div><span>Total</span><b>${money(b.total_amount)}</b></div>
          <div><span>Renter phone</span><b>${b.renter.phone || "—"}</b></div>
          <div><span>Owner phone</span><b>${b.owner.phone || "—"}</b></div>
        </div>
        ${b.renter_message && html`<p><b>Renter's message:</b> ${b.renter_message}</p>`}
        ${b.condition_reports.length > 0 && html`<div className="section"><h4>Condition reports</h4>
          ${b.condition_reports.map((r) => html`<p key=${r.id}><${Pill} value=${r.stage === "pickup" ? "confirmed" : "returned"} label=${human(r.stage)} />
            ${" "}${r.notes} <span className="sub">— ${r.created_by_name}, ${dt(r.created_at)}</span></p>`)}</div>`}
        ${b.payments.length > 0 && html`<div className="section"><h4>Payments</h4><table><tbody>
          ${b.payments.map((p) => html`<tr key=${p.id}><td>${human(p.kind)}</td><td className="money">${money(p.amount)}</td>
            <td><${Pill} value=${p.status} /></td><td className="sub">${p.receipt_no || ""} · ${dt(p.created_at)}</td></tr>`)}
        </tbody></table></div>`}
        ${b.dispute && html`<div className="section"><h4>Dispute</h4><p>${b.dispute.description}</p>
          <p className="sub">Raised by ${b.dispute.raised_by_name} · <${Pill} value=${b.dispute.status} /></p></div>`}
      </div>`}
    <//>`;
  }

  const BOOKING_STATUSES = ["requested", "approved", "confirmed", "active", "returned", "disputed", "completed", "rejected", "cancelled", "expired"];

  function Bookings() {
    const [search, setSearch] = useState("");
    const [status, setStatus] = useState("");
    const [page, setPage] = useState(1);
    const [open, setOpen] = useState(null);
    const [data, error, reload] = useLoad(() => api("admin/bookings/", { query: { search, status, page } }), [search, status, page]);
    return html`<div>
      <${Head} title="Bookings" text="Every rental from request to completion.">
        <${Search} value=${search} onChange=${(v) => { setSearch(v); setPage(1); }} placeholder="Reference, item or person" />
        <${Select} value=${status} onChange=${(v) => { setStatus(v); setPage(1); }} options=${[["", "All statuses"], ...BOOKING_STATUSES.map((s) => [s, human(s)])]} />
      <//>
      ${error && html`<${Err} error=${error} retry=${reload} />`}
      <div className="card table-card">
        ${!data ? html`<${Loading} />` : data.results.length === 0 ? html`<div className="empty">No bookings found.</div>` : html`<table>
          <thead><tr><th></th><th>Booking</th><th>Renter</th><th>Owner</th><th>Dates</th><th>Total</th><th>Status</th></tr></thead>
          <tbody>${data.results.map((b) => html`<tr key=${b.id} className="click" onClick=${() => setOpen(b.id)}>
            <td>${b.listing.cover ? html`<img className="thumb" src=${b.listing.cover} alt="" />` : html`<div className="thumb"></div>`}</td>
            <td><b>${b.reference}</b><div className="sub">${b.listing.title}</div></td>
            <td>${b.renter.full_name}</td><td>${b.owner.full_name}</td>
            <td>${dt(b.start_time)}<div className="sub">to ${dt(b.end_time)}</div></td>
            <td className="money">${money(b.total_amount)}</td><td><${Pill} value=${b.status} label=${b.status_label} /></td>
          </tr>`)}</tbody></table>`}
        <${Pager} page=${page} data=${data} setPage=${setPage} />
      </div>
      ${open && html`<${BookingModal} id=${open} onClose=${() => setOpen(null)} />`}
    </div>`;
  }

  function Payments() {
    const [search, setSearch] = useState("");
    const [page, setPage] = useState(1);
    const [data, error, reload] = useLoad(() => api("admin/payments/", { query: { search, page } }), [search, page]);
    return html`<div>
      <${Head} title="Payments" text="Sandbox charges, rental refunds and deposit refunds.">
        <${Search} value=${search} onChange=${(v) => { setSearch(v); setPage(1); }} placeholder="Receipt, booking or item" />
      <//>
      ${error && html`<${Err} error=${error} retry=${reload} />`}
      <div className="card table-card">
        ${!data ? html`<${Loading} />` : data.results.length === 0 ? html`<div className="empty">No payments yet.</div>` : html`<table>
          <thead><tr><th>Receipt</th><th>Booking</th><th>Type</th><th>Amount</th><th>Status</th><th>Date</th></tr></thead>
          <tbody>${data.results.map((p) => html`<tr key=${p.id}>
            <td><b>${p.receipt_no || "—"}</b><div className="sub">${p.provider_ref}</div></td>
            <td>${p.booking_reference}<div className="sub">${p.listing_title}</div></td>
            <td>${human(p.kind)}</td><td className="money">${p.kind === "charge" ? "" : "− "}${money(p.amount)}</td>
            <td><${Pill} value=${p.status} /></td><td>${dt(p.created_at)}</td>
          </tr>`)}</tbody></table>`}
        <${Pager} page=${page} data=${data} setPage=${setPage} />
      </div>
    </div>`;
  }

  function Reports({ toast }) {
    const [status, setStatus] = useState("open");
    const [page, setPage] = useState(1);
    const [ask, setAsk] = useState(null);
    const [data, error, reload] = useLoad(() => api("admin/reports/", { query: { status, page } }), [status, page]);
    const resolve = (r, actionTaken) => setAsk({
      title: actionTaken ? "Take action on this report" : "Dismiss this report?",
      message: `${human(r.target_type)}: ${r.target_name}. Reason: ${r.reason}`,
      choices: actionTaken ? (r.target_type === "listing"
        ? [["remove_listing", "Remove the listing"], ["none", "No automatic action (note only)"]]
        : [["suspend_user", "Suspend the user"], ["none", "No automatic action (note only)"]]) : null,
      choiceLabel: "Action", label: "Note for the reporter (optional)", ok: actionTaken ? "Confirm action" : "Dismiss",
      danger: actionTaken,
      run: (note, action) => api(`admin/reports/${r.id}/resolve/`, { method: "POST",
        body: { status: actionTaken ? "action_taken" : "dismissed", action: actionTaken ? action : "none", note } })
        .then(() => toast("Report resolved.")),
    });
    return html`<div>
      <${Head} title="Reports" text="Listings and users reported by the community.">
        <${Select} value=${status} onChange=${(v) => { setStatus(v); setPage(1); }}
          options=${[["open", "Open"], ["action_taken", "Action taken"], ["dismissed", "Dismissed"], ["", "All"]]} />
      <//>
      ${error && html`<${Err} error=${error} retry=${reload} />`}
      <div className="card table-card">
        ${!data ? html`<${Loading} />` : data.results.length === 0 ? html`<div className="empty">No reports here.</div>` : html`<table>
          <thead><tr><th>Reported</th><th>Reason</th><th>By</th><th>Date</th><th>Status</th><th></th></tr></thead>
          <tbody>${data.results.map((r) => html`<tr key=${r.id}>
            <td><b>${r.target_name}</b><div className="sub">${human(r.target_type)}${r.target_status ? " · " + human(r.target_status) : ""}</div></td>
            <td style=${{ maxWidth: 320 }}>${r.reason}${r.admin_note && html`<div className="sub">Note: ${r.admin_note}</div>`}</td>
            <td>${r.reporter.full_name}</td><td>${day(r.created_at)}</td><td><${Pill} value=${r.status} /></td>
            <td><div className="row-actions">${r.status === "open" && html`
              <button className="btn small" onClick=${() => resolve(r, false)}>Dismiss</button>
              <button className="btn small danger" onClick=${() => resolve(r, true)}>Take action</button>`}</div></td>
          </tr>`)}</tbody></table>`}
        <${Pager} page=${page} data=${data} setPage=${setPage} />
      </div>
      ${ask && html`<${Ask} ask=${ask} onDone=${(ok) => { setAsk(null); if (ok) reload(); }} />`}
    </div>`;
  }

  function ResolveDispute({ d, onDone, toast }) {
    const [decision, setDecision] = useState("full_refund");
    const [amount, setAmount] = useState("");
    const [note, setNote] = useState("");
    const [error, setError] = useState("");
    const save = async () => {
      try {
        await api(`admin/disputes/${d.id}/resolve/`, { method: "POST", body: {
          decision, note, deduction_amount: decision === "partial_deduction" ? amount : null } });
        toast("Dispute resolved."); onDone(true);
      } catch (e) { setError(e.message); }
    };
    return html`<${Modal} title=${`Resolve dispute · ${d.booking.reference}`} subtitle=${`${d.booking.listing.title} · deposit ${money(d.deposit)}`} onClose=${() => onDone(false)}>
      <div className="section">
        ${error && html`<div className="error">${error}</div>`}
        <p>${d.description}</p>
        <p className="sub">Raised by ${d.raised_by_name} on ${dt(d.created_at)}</p>
        <div className="form-row"><label>Decision on the deposit</label>
          <${Select} value=${decision} onChange=${setDecision} options=${[["full_refund", "Refund the full deposit to the renter"],
            ["partial_deduction", "Deduct part of the deposit for the owner"], ["full_deduction", "Give the whole deposit to the owner"]]} /></div>
        ${decision === "partial_deduction" && html`<div className="form-row"><label>Amount to deduct (PKR, at most ${money(d.deposit)})</label>
          <input className="input" type="number" min="0" max=${d.deposit} value=${amount} onChange=${(e) => setAmount(e.target.value)} /></div>`}
        <div className="form-row"><label>Note to both sides</label>
          <textarea className="input" rows="3" value=${note} onChange=${(e) => setNote(e.target.value)} /></div>
        <div className="actions"><button className="btn" onClick=${() => onDone(false)}>Cancel</button>
          <button className="btn primary" onClick=${save}>Resolve dispute</button></div>
      </div>
    <//>`;
  }

  function Disputes({ toast }) {
    const [status, setStatus] = useState("");
    const [page, setPage] = useState(1);
    const [open, setOpen] = useState(null);
    const [booking, setBooking] = useState(null);
    const [data, error, reload] = useLoad(() => api("admin/disputes/", { query: { status, page } }), [status, page]);
    const review = async (d) => {
      try { await api(`admin/disputes/${d.id}/review/`, { method: "POST" }); toast("Marked as under review."); reload(); }
      catch (e) { toast(e.message); }
    };
    return html`<div>
      <${Head} title="Disputes" text="Decide what happens to the deposit when the item comes back damaged or incomplete.">
        <${Select} value=${status} onChange=${(v) => { setStatus(v); setPage(1); }}
          options=${[["", "All"], ["open", "Open"], ["under_review", "Under review"], ["resolved", "Resolved"]]} />
      <//>
      ${error && html`<${Err} error=${error} retry=${reload} />`}
      <div className="card table-card">
        ${!data ? html`<${Loading} />` : data.results.length === 0 ? html`<div className="empty">No disputes.</div>` : html`<table>
          <thead><tr><th>Booking</th><th>Problem</th><th>Deposit</th><th>Status</th><th></th></tr></thead>
          <tbody>${data.results.map((d) => html`<tr key=${d.id}>
            <td><a href="#" onClick=${(e) => { e.preventDefault(); setBooking(d.booking.id); }}><b>${d.booking.reference}</b></a>
              <div className="sub">${d.booking.listing.title}</div></td>
            <td style=${{ maxWidth: 360 }}>${d.description}<div className="sub">By ${d.raised_by_name} · ${day(d.created_at)}</div>
              ${d.decision && html`<div className="sub">Decision: ${human(d.decision)}${d.deduction_amount ? " · " + money(d.deduction_amount) : ""}</div>`}</td>
            <td className="money">${money(d.deposit)}</td><td><${Pill} value=${d.status} /></td>
            <td><div className="row-actions">
              ${d.status === "open" && html`<button className="btn small" onClick=${() => review(d)}>Start review</button>`}
              ${d.status !== "resolved" && html`<button className="btn small primary" onClick=${() => setOpen(d)}>Resolve</button>`}
            </div></td>
          </tr>`)}</tbody></table>`}
        <${Pager} page=${page} data=${data} setPage=${setPage} />
      </div>
      ${open && html`<${ResolveDispute} d=${open} toast=${toast} onDone=${(ok) => { setOpen(null); if (ok) reload(); }} />`}
      ${booking && html`<${BookingModal} id=${booking} onClose=${() => setBooking(null)} />`}
    </div>`;
  }

  function Catalog({ toast }) {
    const [cats, error, reload] = useLoad(() => api("admin/categories/"), []);
    const [rules, rulesError, reloadRules] = useLoad(() => api("admin/prohibited-items/"), []);
    const [name, setName] = useState("");
    const [desc, setDesc] = useState("");
    const [keyword, setKeyword] = useState("");
    const [ruleType, setRuleType] = useState("prohibited");
    const [ruleNote, setRuleNote] = useState("");
    const run = async (fn, msg, after) => { try { await fn(); toast(msg); after(); } catch (e) { toast(e.message); } };
    const addCat = (e) => { e.preventDefault(); if (!name.trim()) return;
      run(() => api("admin/categories/", { method: "POST", body: { name: name.trim(), description: desc.trim() } }),
        "Category added.", () => { setName(""); setDesc(""); reload(); }); };
    const addRule = (e) => { e.preventDefault(); if (!keyword.trim()) return;
      run(() => api("admin/prohibited-items/", { method: "POST", body: { keyword: keyword.trim(), rule_type: ruleType, note: ruleNote.trim() } }),
        "Rule added.", () => { setKeyword(""); setRuleNote(""); reloadRules(); }); };
    return html`<div>
      <${Head} title="Categories & prohibited items" text="What can be listed on RentEase." />
      <div className="grid two">
        <div className="card">
          <h3>Categories</h3>
          ${error && html`<${Err} error=${error} retry=${reload} />`}
          <form onSubmit=${addCat} style=${{ display: "flex", gap: 8, marginBottom: 12, flexWrap: "wrap" }}>
            <input className="input" style=${{ flex: 1, minWidth: 140 }} placeholder="New category" value=${name} onChange=${(e) => setName(e.target.value)} />
            <input className="input" style=${{ flex: 2, minWidth: 160 }} placeholder="Description" value=${desc} onChange=${(e) => setDesc(e.target.value)} />
            <button className="btn primary">Add</button>
          </form>
          ${!cats ? html`<${Loading} />` : html`<table><tbody>${cats.map((c) => html`<tr key=${c.id}>
            <td><b>${c.name}</b><div className="sub">${c.description}</div></td>
            <td>${c.listing_count ?? 0} items</td>
            <td>${c.is_prohibited ? html`<${Pill} value="rejected" label="Prohibited" />` : c.is_active ? html`<${Pill} value="active" />` : html`<${Pill} value="paused" label="Hidden" />`}</td>
            <td><div className="row-actions">
              <button className="btn small" onClick=${() => run(() => api(`admin/categories/${c.id}/`, { method: "PATCH", body: { is_active: !c.is_active } }),
                c.is_active ? "Category hidden." : "Category shown.", reload)}>${c.is_active ? "Hide" : "Show"}</button>
              <button className="btn small danger" onClick=${() => confirm(`Delete "${c.name}"?`) && run(() => api(`admin/categories/${c.id}/`, { method: "DELETE" }), "Category deleted.", reload)}>Delete</button>
            </div></td></tr>`)}</tbody></table>`}
        </div>
        <div className="card">
          <h3>Prohibited and restricted words</h3>
          <p className="sub" style=${{ marginTop: -6 }}>Listings with a prohibited word are refused; a restricted word sends the listing to admin review.</p>
          ${rulesError && html`<${Err} error=${rulesError} retry=${reloadRules} />`}
          <form onSubmit=${addRule} style=${{ display: "flex", gap: 8, marginBottom: 12, flexWrap: "wrap" }}>
            <input className="input" style=${{ flex: 1, minWidth: 120 }} placeholder="Keyword" value=${keyword} onChange=${(e) => setKeyword(e.target.value)} />
            <select className="input" style=${{ width: "auto" }} value=${ruleType} onChange=${(e) => setRuleType(e.target.value)}>
              <option value="prohibited">Prohibited</option><option value="restricted">Restricted</option></select>
            <input className="input" style=${{ flex: 2, minWidth: 140 }} placeholder="Note shown to owners" value=${ruleNote} onChange=${(e) => setRuleNote(e.target.value)} />
            <button className="btn primary">Add</button>
          </form>
          ${!rules ? html`<${Loading} />` : html`<table><tbody>${rules.map((r) => html`<tr key=${r.id}>
            <td><b>${r.keyword}</b><div className="sub">${r.note}</div></td>
            <td><${Pill} value=${r.rule_type === "prohibited" ? "rejected" : "pending"} label=${human(r.rule_type)} /></td>
            <td><div className="row-actions"><button className="btn small danger" onClick=${() => run(() => api(`admin/prohibited-items/${r.id}/`, { method: "DELETE" }), "Rule deleted.", reloadRules)}>Delete</button></div></td>
          </tr>`)}</tbody></table>`}
        </div>
      </div>
    </div>`;
  }

  function Settings({ toast }) {
    const [items, error, reload] = useLoad(() => api("admin/settings/"), []);
    const [values, setValues] = useState({});
    useEffect(() => { if (items) setValues(Object.fromEntries(items.map((s) => [s.key, s.value]))); }, [items]);
    const save = async () => {
      const changed = Object.fromEntries(Object.entries(values).filter(([k, v]) => items.find((s) => s.key === k)?.value !== v));
      if (!Object.keys(changed).length) { toast("Nothing changed."); return; }
      try { await api("admin/settings/", { method: "PATCH", body: changed }); toast("Settings saved."); reload(); }
      catch (e) { toast(e.message); }
    };
    return html`<div>
      <${Head} title="System settings" text="Fees, time limits and rules used by the booking engine.">
        <button className="btn primary" onClick=${save} disabled=${!items}>Save changes</button>
      <//>
      ${error && html`<${Err} error=${error} retry=${reload} />`}
      <div className="card">${!items ? html`<${Loading} />` : html`<div className="grid two">${items.map((s) => html`<div className="form-row" key=${s.key}>
        <label>${human(s.key)}</label>
        <input className="input" value=${values[s.key] ?? ""} onChange=${(e) => setValues({ ...values, [s.key]: e.target.value })} />
        <span className="sub">${s.description} · changed ${dt(s.updated_at)}</span></div>`)}</div>`}</div>
    </div>`;
  }

  function Audit() {
    const [page, setPage] = useState(1);
    const [data, error, reload] = useLoad(() => api("admin/audit-logs/", { query: { page } }), [page]);
    return html`<div>
      <${Head} title="Audit log" text="Every admin action, newest first." />
      ${error && html`<${Err} error=${error} retry=${reload} />`}
      <div className="card table-card">
        ${!data ? html`<${Loading} />` : data.results.length === 0 ? html`<div className="empty">No admin actions yet.</div>` : html`<table>
          <thead><tr><th>When</th><th>Admin</th><th>Action</th><th>Target</th><th>Details</th></tr></thead>
          <tbody>${data.results.map((a) => html`<tr key=${a.id}>
            <td>${dt(a.created_at)}</td><td>${a.admin_name || a.admin_email || a.admin || "—"}</td><td><b>${human(a.action)}</b></td>
            <td>${human(a.target_type)}<div className="sub">${a.target_id}</div></td>
            <td className="sub" style=${{ maxWidth: 320 }}>${a.details && Object.keys(a.details).length ? JSON.stringify(a.details) : ""}</td>
          </tr>`)}</tbody></table>`}
        <${Pager} page=${page} data=${data} setPage=${setPage} />
      </div>
    </div>`;
  }

  // ------------------------------------------------------------------ shell

  const PAGES = [
    ["dashboard", "Dashboard", "📊", Dashboard],
    ["users", "Users", "👥", Users],
    ["listings", "Listings", "🧰", Listings],
    ["bookings", "Bookings", "📅", Bookings],
    ["payments", "Payments", "💳", Payments],
    ["reports", "Reports", "🚩", Reports],
    ["disputes", "Disputes", "⚖️", Disputes],
    ["catalog", "Categories", "🗂️", Catalog],
    ["settings", "Settings", "⚙️", Settings],
    ["audit", "Audit log", "📜", Audit],
  ];

  function Shell({ user, onLogout }) {
    const [page, setPage] = useState(location.hash.slice(1) || "dashboard");
    const [counts, setCounts] = useState({});
    const [msg, toast] = useToast();
    const go = (p) => { location.hash = p; setPage(p); };
    useEffect(() => {
      api("admin/stats/").then((s) => setCounts({ listings: s.listings.pending_review, reports: s.open_reports, disputes: s.open_disputes }), () => {});
    }, [page]);
    const entry = PAGES.find((p) => p[0] === page) || PAGES[0];
    const Page = entry[3];
    return html`<div className="shell">
      <aside className="side">
        <div className="brand"><img src="logo.svg" alt="RentEase logo" /><div><b>RentEase</b><span>Admin dashboard</span></div></div>
        <nav className="nav">${PAGES.map(([key, label, icon]) => html`<button key=${key} className=${key === entry[0] ? "on" : ""} onClick=${() => go(key)}>
          <span className="ico">${icon}</span>${label}${counts[key] > 0 && html`<span className="count">${counts[key]}</span>`}</button>`)}</nav>
        <div className="me"><b>${user.full_name}</b><div style=${{ opacity: .75 }}>${user.email}</div>
          <button className="btn small light" onClick=${onLogout}>Log out</button></div>
      </aside>
      <main className="main"><${Page} key=${entry[0]} go=${go} toast=${toast} /></main>
      ${msg && html`<div className="toast">${msg}</div>`}
    </div>`;
  }

  function Login({ onLogin }) {
    const [email, setEmail] = useState("");
    const [password, setPassword] = useState("");
    const [error, setError] = useState("");
    const [busy, setBusy] = useState(false);
    const submit = async (e) => {
      e.preventDefault(); setBusy(true); setError("");
      try {
        const j = await api("auth/login/", { method: "POST", body: { email, password } });
        if (j.user.role !== "admin") throw new Error("This dashboard is for admins. Owners and renters use the RentEase app.");
        store.save(j.access, j.refresh); onLogin(j.user);
      } catch (err) { setError(err.message); setBusy(false); }
    };
    return html`<div className="login"><form className="login-card" onSubmit=${submit}>
      <img src="logo.svg" alt="RentEase logo" width="56" height="56" />
      <h1>RentEase Admin</h1><p>Sign in to manage users, listings, bookings and disputes.</p>
      ${error && html`<div className="error">${error}</div>`}
      <label>Email</label><input className="input" type="email" autoFocus required value=${email} onChange=${(e) => setEmail(e.target.value)} />
      <label>Password</label><input className="input" type="password" required value=${password} onChange=${(e) => setPassword(e.target.value)} />
      <button className="btn primary" style=${{ width: "100%", marginTop: 20, padding: 12 }} disabled=${busy}>${busy ? "Signing in…" : "Sign in"}</button>
      <div className="hint">Sample data: <b>admin@demo.test</b>, password <b>Demo-pass-2026</b> (local demo only).</div>
    </form></div>`;
  }

  function App() {
    const [user, setUser] = useState(undefined);
    useEffect(() => {
      onLoggedOut = () => setUser(null);
      if (!store.access) { setUser(null); return; }
      api("auth/me/").then((u) => setUser(u.role === "admin" ? u : null), () => setUser(null));
    }, []);
    const logout = async () => {
      try { if (store.refresh) await api("auth/logout/", { method: "POST", body: { refresh: store.refresh } }); } catch (e) { /* ignore */ }
      store.clear(); setUser(null);
    };
    if (user === undefined) return html`<div className="boot">Loading RentEase admin…</div>`;
    return user ? html`<${Shell} user=${user} onLogout=${logout} />` : html`<${Login} onLogin=${setUser} />`;
  }

  ReactDOM.createRoot(document.getElementById("root")).render(html`<${App} />`);
})();
