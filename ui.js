"use strict";

const menu = document.querySelector(".menu");
menu.hidden = false;
menu.addEventListener("click", () => {
   menu.setAttribute("aria-expanded", menu.getAttribute("aria-expanded") !== "true");
});

function closeMenu() {
   if (menu.getAttribute("aria-expanded") !== "true") return;
   menu.setAttribute("aria-expanded", "false");
   if (menu.offsetWidth) menu.focus({ preventScroll: true });
}

document.addEventListener("keydown", event => {
   if (event.key === "Escape") closeMenu();
});

const listen = document.querySelector("#listen");
if (listen) {
   const dialog = document.createElement("dialog");
   dialog.setAttribute("aria-label", "Subscribe to the podcast");
   dialog.innerHTML = '<form method="dialog"><button aria-label="Close">×</button></form>';
   const services = listen.cloneNode(true);
   services.removeAttribute("id");
   services.className = "services";
   dialog.append(services);
   document.body.append(dialog);
   document.querySelector(".subscribe").addEventListener("click", event => {
      event.preventDefault();
      closeMenu();
      dialog.showModal();
   });
}

function shareEpisode(button, url, title) {
   button.hidden = false;
   button.addEventListener("click", async () => {
      if (navigator.share) {
         try {
            await navigator.share({ title, url });
            return;
         } catch (error) {
            if (error.name === "AbortError") return;
            console.warn("Sharing failed. Trying clipboard instead.", error);
         }
      }
      try {
         await navigator.clipboard.writeText(url);
         const label = button.textContent;
         button.textContent = "Link copied";
         button.disabled = true;
         setTimeout(() => {
            button.textContent = label;
            button.disabled = false;
         }, 2000);
      } catch (error) {
         console.warn("Could not copy episode link.", error);
         window.prompt("Copy this episode link:", url);
      }
   });
}

function clock(seconds) {
   return Math.floor(seconds / 60) + ":" + String(Math.floor(seconds % 60)).padStart(2, "0");
}

let playing;

function setupPlayer(audio, play, recording) {
   const controls = document.createElement("div");
   controls.className = "player";
   controls.innerHTML = `
      <button type="button" class="skip" aria-label="Back 15 seconds">↶<small>15</small></button>
      <button type="button" class="skip" aria-label="Forward 15 seconds">↷<small>15</small></button>
      <span class="elapsed"></span>
      <div class="timeline">
         <div class="wave" aria-hidden="true"></div>
         <span class="buffering" role="status"></span>
         <input type="range" min="0" value="0" aria-label="Playback position">
      </div>
      <span class="total"></span>
      <button type="button" class="speed" aria-label="Playback speed: 1×">1×</button>
      <button type="button" class="mute" aria-label="Mute"><i class="fa-solid fa-volume-high"></i></button>`;
   if (!play) {
      play = document.createElement("button");
      play.className = "play";
      controls.prepend(play);
      play.addEventListener("click", togglePlayback);
   }

   const elapsed = controls.querySelector(".elapsed");
   const total = controls.querySelector(".total");
   const seek = controls.querySelector("input");
   const wave = controls.querySelector(".wave");
   const buffering = controls.querySelector(".buffering");
   const speed = controls.querySelector(".speed");
   const mute = controls.querySelector(".mute");
   const skips = controls.querySelectorAll(".skip");
   const status = document.createElement("p");
   status.setAttribute("role", "status");
   audio.after(controls, status);
   audio.controls = false;

   // Decorative bars; only the played portion reflects the recording.
   for (let i = 0; i < 100; i++) {
      const bar = document.createElement("span");
      bar.style.setProperty("--start", i + "%");
      bar.style.height = 12 + Math.abs(Math.sin(i * 4.3) * Math.cos(i * 0.35)) * 88 + "%";
      wave.append(bar);
   }

   function updatePlay() {
      play.classList.toggle("playing", !audio.paused);
      play.setAttribute("aria-label", (audio.paused ? "Play " : "Pause ") + audio.getAttribute("aria-label"));
   }

   function updateTime() {
      const duration = Number.isFinite(audio.duration) ? audio.duration : Number(audio.dataset.duration);
      elapsed.textContent = clock(audio.currentTime);
      total.textContent = clock(duration);
      seek.max = Math.ceil(duration);
      seek.value = audio.currentTime;
      seek.setAttribute("aria-valuetext", `${elapsed.textContent} of ${total.textContent}`);
      wave.style.setProperty("--played", `${100 * audio.currentTime / duration}%`);
   }

   let bufferTimer;
   function clearBuffering() {
      clearTimeout(bufferTimer);
      buffering.textContent = "";
   }

   function failure() {
      clearBuffering();
      status.textContent = "Audio unavailable. ";
      const link = document.createElement("a");
      link.href = recording;
      link.textContent = "Listen on RSS.com ↗";
      status.append(link);
      updatePlay();
   }

   audio.addEventListener("error", failure);
   audio.addEventListener("play", () => {
      if (playing && playing !== audio) playing.pause();
      playing = audio;
      status.textContent = "";
      updatePlay();
   });
   audio.addEventListener("waiting", () => {
      clearTimeout(bufferTimer);
      bufferTimer = setTimeout(() => {
         if (!audio.paused && !audio.error && audio.readyState < HTMLMediaElement.HAVE_FUTURE_DATA) {
            buffering.textContent = "Buffering…";
         }
      }, 300);
   });
   audio.addEventListener("playing", clearBuffering);
   audio.addEventListener("pause", () => {
      clearBuffering();
      updatePlay();
   });
   audio.addEventListener("timeupdate", updateTime);
   audio.addEventListener("durationchange", updateTime);
   async function togglePlayback() {
      if (!audio.paused) return audio.pause();
      try {
         if (audio.error) audio.load();
         await audio.play();
      } catch (error) {
         if (error.name !== "AbortError") failure();
      }
   }

   function jump(position) {
      if (!audio.readyState) audio.preload = "metadata";
      audio.currentTime = Math.min(position, audio.duration || Number(audio.dataset.duration));
      updateTime();
   }
   seek.addEventListener("input", () => jump(seek.valueAsNumber));
   skips[0].addEventListener("click", () => jump(Math.max(0, audio.currentTime - 15)));
   skips[1].addEventListener("click", () => jump(audio.currentTime + 15));
   speed.addEventListener("click", () => {
      audio.playbackRate = audio.playbackRate >= 2 ? 0.75 : audio.playbackRate + 0.25;
      speed.textContent = audio.playbackRate + "×";
      speed.setAttribute("aria-label", "Playback speed: " + speed.textContent);
   });
   mute.addEventListener("click", () => {
      audio.muted = !audio.muted;
      mute.setAttribute("aria-label", audio.muted ? "Unmute" : "Mute");
      mute.firstElementChild.className = "fa-solid " + (audio.muted ? "fa-volume-xmark" : "fa-volume-high");
   });
   updatePlay();
   updateTime();
   return togglePlayback;
}

const detail = document.querySelector(".episode");
if (detail) {
   const audio = detail.querySelector("audio");
   const recording = detail.querySelector(".recording");
   if (audio) {
      setupPlayer(audio, null, recording.href);
      recording.hidden = true;
   }
   shareEpisode(detail.querySelector(".share"), document.querySelector('link[rel="canonical"]').href, document.title);
}

function createRow(ep, latest) {
   const row = document.querySelector("#row").content.firstElementChild.cloneNode(true);
   const id = ep.file.slice("Episode".length, -".json".length);
   row.id = "Ep" + id;
   const title = row.querySelector("h2 a");
   title.id = "ep" + id;
   title.href = new URL("episodes/" + ep.file.replace(/\.json$/, ".html"), document.baseURI).href;
   title.textContent = ep.title;
   row.querySelector(".meta b").textContent = "EP " + ep.number;
   const date = row.querySelector("time");
   if (ep.date) date.textContent = ep.date.replace(/(\d+)(?:st|nd|rd|th)\b/, "$1").replace(/\b([A-Z][a-z]{2})[a-z]+/, "$1");
   else date.remove();
   const runtime = row.querySelector(".runtime");
   if (ep.duration) runtime.textContent = clock(ep.duration);
   else runtime.remove();
   if (latest) {
      const flag = document.createElement("span");
      flag.className = "flag";
      flag.textContent = "Latest";
      row.querySelector(".meta").append(flag);
   }
   row.querySelector(".info p").textContent = ep.byline || "";
   const drawer = row.querySelector(".drawer");
   drawer.id = "Content-" + row.id;
   drawer.querySelector("p").textContent = ep.teaser || ep.summary;
   const more = drawer.querySelector(".more");
   more.href = title.href;
   const transcript = drawer.querySelector(".transcript");
   if (ep.transcript) transcript.href = ep.transcript;
   else transcript.remove();
   shareEpisode(drawer.querySelector(".share"), title.href, ep.title);

   const toggle = row.querySelector(".toggle");
   toggle.setAttribute("aria-controls", drawer.id);
   toggle.setAttribute("aria-label", "Details for episode " + ep.number);
   const play = row.querySelector(".play");
   if (ep.placeholder) {
      play.remove();
      more.textContent = "Episode details →";
   }
   play.setAttribute("aria-label", "Play episode " + ep.number);
   let audio;
   let togglePlayback;
   function expand(open) {
      toggle.setAttribute("aria-expanded", open);
      drawer.inert = !open;
      drawer.hidden = !open;
      if (!open) {
         audio?.pause();
      } else if (!audio && ep.audioUrl) {
         audio = document.createElement("audio");
         audio.preload = "none";
         audio.src = ep.audioUrl;
         audio.dataset.duration = ep.duration;
         audio.setAttribute("aria-label", "episode " + ep.number);
         drawer.querySelector(".actions").before(audio);
         togglePlayback = setupPlayer(audio, play, ep.recording);
      }
   }
   toggle.addEventListener("click", () => expand(drawer.hidden));
   play.addEventListener("click", () => {
      if (!ep.audioUrl) {
         window.location.assign(title.href);
         return;
      }
      expand(true);
      togglePlayback();
   });
   const topics = ep.topics || [];
   const text = [ep.number, ep.title, ep.byline, ep.summary, ep.teaser, ...topics].join(" ");
   return { row, expand, topics, text: text.toLowerCase(), title: ep.title, number: ep.number };
}

async function fetchEpisodes(file) {
   const response = await fetch("data/" + file, { cache: "no-cache" });
   if (!response.ok) throw new Error(`Library request failed: ${response.status}`);
   const { episodes } = await response.json();
   if (!episodes?.length) throw new Error("No episodes in the library index.");
   return episodes;
}

async function loadLibrary(container) {
   let episodes;
   try {
      episodes = await fetchEpisodes("episodes-index.json");
   } catch (error) {
      console.warn("Library index unavailable. Loading full episode data.", error);
      episodes = await fetchEpisodes("episodes.json");
      for (const ep of episodes) {
         ep.file = `Episode${String(ep.number).padStart(ep.number >= 100 ? 4 : 3, "0")}.json`;
         if (ep.placeholder) {
            ep.summary = ep.contentHtml;
            continue;
         }
         ep.byline = ep.guests?.length ? "With " + ep.guests.map(guest => guest.name).join(" and ") : ep.hosts;
         ep.summary = ep.title;
         const id = ep.contentHtml.match(/rss\.com\/(?:podcasts\/)?azsecpodcast\/(\d+)/)?.[1];
         ep.recording = id ? `https://rss.com/podcasts/azsecpodcast/${id}/` : "episodes/";
         if (id && ep.hasTranscript) ep.transcript = ep.recording + "?tab=transcript";
      }
   }
   const rows = episodes.map((ep, i) => createRow(ep, i === 0));
   container.replaceChildren(...rows.map(item => item.row));
   const tools = document.querySelector("#tools");
   tools.hidden = false;
   const search = tools.querySelector("input");
   const sort = tools.querySelector("select");
   const group = tools.querySelector("#topics");
   const topics = new Set(rows.flatMap(item => item.topics));
   for (const name of [...topics].sort()) {
      const button = document.createElement("button");
      button.value = name;
      button.textContent = name;
      button.setAttribute("aria-pressed", "false");
      group.append(button);
   }
   const filters = group.querySelectorAll("button");
   const results = document.querySelector("#results");
   const count = document.querySelector("#count");
   let topic = "";

   function filter() {
      const terms = search.value.toLowerCase().match(/\S+/g) || [];
      let visible = 0;
      for (const { row, text, topics } of rows) {
         row.hidden = (topic !== "" && !topics.includes(topic)) || !terms.every(term => text.includes(term));
         if (row.hidden) row.querySelector("audio")?.pause();
         else visible++;
      }
      count.textContent = topic || terms.length ? `${visible} of ${rows.length}` : `${rows.length} total`;
      results.textContent = visible ? "" : "No episodes found. Try another search or choose All.";
   }
   filters.forEach(button => button.addEventListener("click", () => {
      filters.forEach(other => other.setAttribute("aria-pressed", other === button));
      topic = button.value;
      filter();
   }));
   search.addEventListener("input", filter);
   sort.addEventListener("change", () => {
      const ordered = sort.value === "oldest" ? [...rows].reverse() : rows;
      for (const { row } of ordered) {
         if (container.moveBefore) container.moveBefore(row, null);
         else container.append(row);
      }
   });
   document.addEventListener("keydown", event => {
      if (event.key === "/" && !event.ctrlKey && !event.altKey && !event.metaKey && event.target !== search) {
         event.preventDefault();
         search.focus();
      }
   });
   filter();
   const siteTitle = document.title;
   function openHash() {
      const id = location.hash.match(/^#ep(\d+)$/i);
      const item = id && rows.find(entry => entry.number === Number(id[1]));
      document.title = item ? `${siteTitle} - Episode ${item.number} - ${item.title}` : siteTitle;
      if (!item) return;
      if (item.row.hidden) {
         search.value = "";
         filters[0].click();
      }
      item.expand(true);
      item.row.scrollIntoView();
   }
   window.addEventListener("hashchange", openHash);
   openHash();
}

const container = document.querySelector("#episodes-container");
if (container) {
   loadLibrary(container).catch(error => {
      console.error("Unable to load episode library.", error);
      document.querySelector("#results").textContent = "The interactive library is unavailable.";
   });
}
