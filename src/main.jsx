import React, { useEffect, useMemo, useState } from "react";
import { createRoot } from "react-dom/client";
import { createClient } from "@supabase/supabase-js";
import {
  Asterisk,
  BookOpen,
  Clock3,
  Flame,
  History,
  LogOut,
  Plus,
  RefreshCw,
  Shield,
  Shuffle,
  Users,
  Trophy,
  Play,
  Check,
  Eye,
  LockKeyhole,
} from "lucide-react";
import "./style.css";
const url = import.meta.env.VITE_SUPABASE_URL,
  key = import.meta.env.VITE_SUPABASE_ANON_KEY,
  sb = url && key ? createClient(url, key) : null;
const cats = [
  "Этика и философия",
  "Абсурд и юмор",
  "Личные вопросы",
  "Экономика и бизнес",
  "Эмиграция и страны",
  "Психология и отношения",
  "Общество и политика",
  "Наука и исследования",
];
function App() {
  const [session, S] = useState(null),
    [profile, P] = useState(null),
    [screen, V] = useState("home"),
    [tab, T] = useState("roulette"),
    [email, E] = useState(""),
    [password, W] = useState(""),
    [error, X] = useState(""),
    [loading, L] = useState(false),
    [meeting, M] = useState(null),
    [members, Q] = useState([]),
    [topics, U] = useState([]),
    [topic, H] = useState(null),
    [seconds, D] = useState(0),
    [running, R] = useState(false),
    [rating, G] = useState(0),
    [thought, F] = useState(""),
    [mission, N] = useState(null),
    [history, J] = useState([]),
    [notice, Z] = useState("");
  useEffect(() => {
    if (!sb) return;
    sb.auth.getSession().then(({ data }) => S(data.session));
    const {
      data: { subscription },
    } = sb.auth.onAuthStateChange((_e, s) => S(s));
    return () => subscription.unsubscribe();
  }, []);
  useEffect(() => {
    if (!session || !sb) return;
    (async () => {
      let { data: p } = await sb
        .from("profiles")
        .select("*")
        .eq("id", session.user.id)
        .maybeSingle();
      P(p);
      await refresh();
    })();
  }, [session]);
  async function refresh() {
    if (!sb || !session) return;
    let { data: m } = await sb
      .from("meetings")
      .select("*")
      .eq("status", "active")
      .order("created_at", { ascending: false })
      .limit(1)
      .maybeSingle();
    M(m);
    if (m) {
      const [{ data: mem }, { data: used }, { data: mis }] = await Promise.all([
        sb
          .from("meeting_members")
          .select("*,profiles(display_name)")
          .eq("meeting_id", m.id),
        sb.from("meeting_topics").select("topic_id").eq("meeting_id", m.id),
        sb
          .from("secret_missions")
          .select("*")
          .eq("meeting_id", m.id)
          .eq("user_id", session.user.id)
          .order("slot"),
      ]);
      Q(mem || []);
      N((mis || []).find((x) => x.status === "active") || null);
      const ids = (used || []).map((x) => x.topic_id);
      let { data: t } = await sb
        .from("topics")
        .select("*")
        .not(
          "id",
          "in",
          `(${ids.length ? ids.join(",") : "00000000-0000-0000-0000-000000000000"})`,
        )
        .limit(240);
      U(t || []);
    }
    let { data: h } = await sb
      .from("meetings")
      .select("*,meeting_members(id),meeting_topics(id)")
      .eq("status", "ended")
      .order("ended_at", { ascending: false })
      .limit(20);
    J(h || []);
  }
  useEffect(() => {
    if (!meeting || !sb) return;
    let ch = sb
      .channel("meeting-" + meeting.id)
      .on(
        "postgres_changes",
        {
          event: "*",
          schema: "public",
          table: "meeting_topics",
          filter: `meeting_id=eq.${meeting.id}`,
        },
        refresh,
      )
      .on(
        "postgres_changes",
        {
          event: "*",
          schema: "public",
          table: "meeting_members",
          filter: `meeting_id=eq.${meeting.id}`,
        },
        refresh,
      )
      .on(
        "postgres_changes",
        {
          event: "*",
          schema: "public",
          table: "secret_missions",
          filter: `meeting_id=eq.${meeting.id}`,
        },
        refresh,
      )
      .subscribe();
    return () => sb.removeChannel(ch);
  }, [meeting?.id]);
  useEffect(() => {
    if (!running) return;
    const i = setInterval(() => D((x) => x + 1), 1000);
    return () => clearInterval(i);
  }, [running]);
  async function act(fn) {
    try {
      L(true);
      X("");
      await fn();
    } catch (e) {
      X(e.message || "Что-то пошло не так");
    } finally {
      L(false);
    }
  }
  const login = () =>
    act(async () => {
      let { error } = await sb.auth.signInWithPassword({ email, password });
      if (error) throw error;
    });
  const start = () =>
    act(async () => {
      let { data, error } = await sb.rpc("start_meeting");
      if (error) throw error;
      M(data);
      await refresh();
    });
  const roll = () =>
    act(async () => {
      if (!topics.length)
        throw Error("Темы закончились — добавьте новые в библиотеке.");
      let t = topics[Math.floor(Math.random() * topics.length)];
      let { error } = await sb.rpc("draw_topic", { p_topic_id: t.id });
      if (error) throw error;
      H(t);
      D(0);
      R(false);
      G(0);
      F("");
      await refresh();
    });
  const saveFeedback = () =>
    act(async () => {
      if (rating < 1 || thought.trim().length < 2)
        throw Error("Поставьте оценку и запишите мысль.");
      let { error } = await sb.rpc("submit_topic_feedback", {
        p_topic_id: topic.id,
        p_rating: rating,
        p_thought: thought.trim(),
      });
      if (error) throw error;
      H(null);
      await refresh();
      toast("Записано. Результаты откроются в итогах вечера.");
    });
  const assign = () =>
    act(async () => {
      let { error } = await sb.rpc("deal_next_mission");
      if (error) throw error;
      await refresh();
    });
  const toast = (x) => {
    Z(x);
    setTimeout(() => Z(""), 3200);
  };
  if (!sb)
    return (
      <div className="setup">
        <div className="sigil">✳</div>
        <p className="eyebrow">PRIVATE MEMBERS CLUB</p>
        <h1>
          FOUR
          <br />
          TIGERS
        </h1>
        <p>
          Для запуска подключите Supabase и заполните <code>.env</code> по
          образцу <code>.env.example</code>.
        </p>
        <a href="./README.md">Инструкция по настройке →</a>
      </div>
    );
  if (!session)
    return (
      <main className="login">
        <div className="brandmark">✳</div>
        <p className="eyebrow">PRIVATE MEMBERS CLUB</p>
        <h1>
          FOUR
          <br />
          TIGERS
        </h1>
        <p className="muted">Хорошая компания. Сомнительные идеи.</p>
        <div className="form">
          <label>
            Электронная почта
            <input
              type="email"
              value={email}
              onChange={(e) => E(e.target.value)}
              placeholder="name@example.com"
            />
          </label>
          <label>
            Пароль
            <input
              type="password"
              value={password}
              onChange={(e) => W(e.target.value)}
              placeholder="••••••••"
              onKeyDown={(e) => e.key === "Enter" && login()}
            />
          </label>
          {error && <p className="error">{error}</p>}
          <button className="primary full" disabled={loading} onClick={login}>
            Войти в клуб <LockKeyhole size={16} />
          </button>
          <p className="hint">
            Учетные записи создаются администратором клуба.
          </p>
        </div>
      </main>
    );
  return (
    <div className="app">
      <header>
        <div className="brand">
          <span>✳</span>
          <div>
            <b>FOUR TIGERS</b>
            <small>PRIVATE MEMBERS CLUB</small>
          </div>
        </div>
        <button
          className="iconbtn"
          onClick={() => sb.auth.signOut()}
          title="Выйти"
        >
          <LogOut size={17} />
        </button>
      </header>
      <main>
        <section className="hero">
          <div className="hero-meta">
            <span className="live">
              <i /> {meeting ? "ВЕЧЕР ИДЕТ" : "КЛУБ ОТКРЫТ"}
            </span>
            <span>
              {new Date().toLocaleDateString("ru-RU", {
                day: "numeric",
                month: "long",
                year: "numeric",
              })}
            </span>
          </div>
          <h1>
            {meeting ? "Вечер клуба" : "Ваш закрытый клуб"}
            <br />
            <em>
              {meeting
                ? `№ ${String(meeting.number || 1).padStart(2, "0")}`
                : "Four Tigers"}
            </em>
          </h1>
          <div className="hero-bottom">
            <span>
              <Users size={15} /> {members.length || 4} участника
            </span>
            {!meeting ? (
              <button className="primary" onClick={start}>
                <Play size={15} /> Начать вечер
              </button>
            ) : (
              <span className="code">
                Код гостя · {meeting.guest_code || "••••••"}
              </span>
            )}
          </div>
        </section>
        <nav className="tabs">
          {[
            ["roulette", "Рулетка"],
            ["missions", "Миссии"],
            ["archive", "Архив"],
            ["ranking", "Рейтинг"],
            ["library", "Библиотека"],
          ].map(([k, l]) => (
            <button
              className={tab === k ? "selected" : ""}
              onClick={() => T(k)}
              key={k}
            >
              {l}
            </button>
          ))}
        </nav>
        {tab === "roulette" && (
          <section className="game">
            <div className="section-head">
              <div>
                <p className="eyebrow">01 / DISCUSSION ROULETTE</p>
                <h2>Рулетка дискуссий</h2>
              </div>
              <Asterisk className="olive" />
            </div>
            {topic ? (
              <div className="topic-card">
                <span className="tag">{topic.category}</span>
                <h3>{topic.body}</h3>
                <div className="timer">
                  <Clock3 size={18} />
                  <strong>
                    {String(Math.floor(seconds / 60)).padStart(2, "0")}:
                    {String(seconds % 60).padStart(2, "0")}
                  </strong>
                </div>
                <div className="actions">
                  <button className="secondary" onClick={() => R(!running)}>
                    {running ? "Пауза" : "Старт таймера"}
                  </button>
                  <button className="secondary" onClick={() => D(seconds + 30)}>
                    +30 сек
                  </button>
                </div>
                <div className="feedback">
                  <label>
                    Оценка темы <span>{rating || "—"} / 10</span>
                  </label>
                  <input
                    type="range"
                    min="1"
                    max="10"
                    value={rating || 1}
                    onChange={(e) => G(+e.target.value)}
                  />
                  <label>Самая интересная мысль</label>
                  <textarea
                    value={thought}
                    onChange={(e) => F(e.target.value)}
                    placeholder="Запишите мысль, к которой захочется вернуться…"
                  />
                  <button className="primary full" onClick={saveFeedback}>
                    Сохранить и завершить <Check size={16} />
                  </button>
                </div>
              </div>
            ) : (
              <div className="roulette-empty">
                <div className="wheel">✳</div>
                <p>
                  {meeting
                    ? "Случайная тема. Обсуждаем обязательно."
                    : "Начните вечер, чтобы крутить рулетку"}
                </p>
                <button
                  className="primary"
                  disabled={!meeting || loading}
                  onClick={roll}
                >
                  <Shuffle size={16} /> Крутить рулетку
                </button>
              </div>
            )}
          </section>
        )}
        {tab === "missions" && (
          <section className="game">
            <div className="section-head">
              <div>
                <p className="eyebrow">02 / SECRET MISSIONS</p>
                <h2>Тайные миссии</h2>
              </div>
              <Shield className="olive" />
            </div>
            {!meeting ? (
              <div className="empty">
                Начните вечер, чтобы раздать секретные задания.
              </div>
            ) : mission ? (
              <div className="mission-card">
                <span className="tag">МИССИЯ {mission.slot} ИЗ 3</span>
                <Eye size={20} />
                <h3>{mission.mission_text || "Ваше задание загружается"}</h3>
                <p>
                  Остальные не увидят задание до раскрытия. Отметка о выполнении
                  защитит миссию от разоблачения.
                </p>
                <button
                  className="primary full"
                  onClick={() =>
                    act(async () => {
                      let { error } = await sb.rpc("complete_mission", {
                        p_mission_id: mission.id,
                      });
                      if (error) throw error;
                      await refresh();
                    })
                  }
                >
                  Я выполнил(а) миссию <Check size={16} />
                </button>
                <button
                  className="textbtn"
                  onClick={() =>
                    act(async () => {
                      let { error } = await sb.rpc("replace_mission", {
                        p_mission_id: mission.id,
                      });
                      if (error) throw error;
                      await refresh();
                    })
                  }
                >
                  Заменить (1 раз за вечер) <RefreshCw size={14} />
                </button>
                <button
                  className="textbtn"
                  onClick={() =>
                    act(async () => {
                      let { data, error } = await sb.rpc(
                        "accuse_random_member",
                      );
                      if (error) throw error;
                      toast(data?.message || "Обвинение отправлено");
                      await refresh();
                    })
                  }
                >
                  Подозреваю участника <Shield size={14} />
                </button>
              </div>
            ) : (
              <div className="roulette-empty">
                <div className="wheel">♠</div>
                <p>
                  По одной миссии за раз. Следующая откроется после завершения
                  предыдущей.
                </p>
                <button className="primary" onClick={assign}>
                  <Flame size={16} /> Получить миссию
                </button>
              </div>
            )}
          </section>
        )}
        {tab === "archive" && (
          <section className="game">
            <Heading
              icon={<History />}
              eyebrow="03 / CLUB ARCHIVE"
              title="История вечеров"
            />
            {history.length ? (
              history.map((h, i) => (
                <article className="row" key={h.id}>
                  <span className="round">
                    {String(history.length - i).padStart(2, "0")}
                  </span>
                  <div>
                    <b>Вечер клуба № {h.number || history.length - i}</b>
                    <small>
                      {new Date(h.ended_at || h.created_at).toLocaleDateString(
                        "ru-RU",
                      )}{" "}
                      · {h.meeting_members?.length || 0} участников
                    </small>
                  </div>
                  <span className="tag">Завершен</span>
                </article>
              ))
            ) : (
              <div className="empty">История встреч появится здесь.</div>
            )}
          </section>
        )}
        {tab === "ranking" && (
          <section className="game">
            <Heading
              icon={<Trophy />}
              eyebrow="04 / CLUB RANKING"
              title="Рейтинг клуба"
            />
            <div className="empty">
              Баллы за миссии и разоблачения суммируются здесь. Данные доступны
              после подключения первого вечера.
            </div>
            {members.map((m, i) => (
              <article className="row" key={m.id}>
                <span className="round">0{i + 1}</span>
                <div>
                  <b>{m.profiles?.display_name || "Участник"}</b>
                  <small>Рейтинг клуба</small>
                </div>
                <strong>— очков</strong>
              </article>
            ))}
          </section>
        )}
        {tab === "library" && <Library sb={sb} onToast={toast} />}
        <footer>
          <span>✳</span>
          <p>
            Четверо за столом.
            <br />
            Мнений — значительно больше.
          </p>
          <small>FOUR TIGERS · EST. 2026</small>
        </footer>
      </main>
      {notice && <div className="toast">{notice}</div>}
    </div>
  );
}
function Heading({ icon, eyebrow, title }) {
  return (
    <div className="section-head">
      <div>
        <p className="eyebrow">{eyebrow}</p>
        <h2>{title}</h2>
      </div>
      <span className="olive">{icon}</span>
    </div>
  );
}
function Library({ sb, onToast }) {
  const [items, I] = useState([]),
    [kind, K] = useState("topics"),
    [cat, C] = useState("Этика и философия"),
    [text, Q] = useState("");
  useEffect(() => {
    sb.from(kind)
      .select("*")
      .order("created_at", { ascending: false })
      .limit(25)
      .then(({ data }) => I(data || []));
  }, [kind]);
  return (
    <section className="game">
      <Heading
        icon={<BookOpen />}
        eyebrow="05 / CLUB LIBRARY"
        title="Библиотека"
      />
      <div className="switch">
        <button
          className={kind === "topics" ? "active" : ""}
          onClick={() => K("topics")}
        >
          Темы
        </button>
        <button
          className={kind === "missions" ? "active" : ""}
          onClick={() => K("missions")}
        >
          Миссии
        </button>
      </div>
      {kind === "topics" && (
        <select value={cat} onChange={(e) => C(e.target.value)}>
          {cats.map((c) => (
            <option key={c}>{c}</option>
          ))}
        </select>
      )}
      <div className="addline">
        <input
          value={text}
          onChange={(e) => Q(e.target.value)}
          placeholder={
            kind === "topics"
              ? "Добавить тему для обсуждения"
              : "Добавить тайную миссию"
          }
        />
        <button
          className="primary"
          onClick={async () => {
            if (!text.trim()) return;
            let row =
              kind === "topics"
                ? {
                    body: text.trim(),
                    category: cat,
                    created_by: (await sb.auth.getUser()).data.user.id,
                    custom: true,
                  }
                : {
                    body: text.trim(),
                    category: "Авторская",
                    created_by: (await sb.auth.getUser()).data.user.id,
                    custom: true,
                  };
            let { error } = await sb.from(kind).insert(row);
            if (error) onToast(error.message);
            else {
              Q("");
              let { data } = await sb
                .from(kind)
                .select("*")
                .order("created_at", { ascending: false })
                .limit(25);
              I(data || []);
              onToast("Добавлено в библиотеку");
            }
          }}
        >
          <Plus size={16} />
        </button>
      </div>
      {items.map((x) => (
        <article className="library-item" key={x.id}>
          {kind === "topics" && <small>{x.category}</small>}
          {x.body || x.text}
        </article>
      ))}
      <p className="hint">
        Предложенная база: 240 тем и 180 миссий. Ее наполнение запускается
        скриптом после миграций.
      </p>
    </section>
  );
}
createRoot(document.getElementById("root")).render(<App />);
