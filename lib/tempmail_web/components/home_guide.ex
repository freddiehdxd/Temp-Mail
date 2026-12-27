defmodule TempmailWeb.HomeGuide do
  use Phoenix.Component
  import TempmailWeb.CoreComponents

  attr :locale, :string, required: true
  attr :total_stats, :map, required: true

  def guide(assigns) do
    ~H"""
    <div class="tm-guide">
      <div class="tm-guide-inner">
        <section id="how-it-works">
          <h2>{t(@locale, "howItWorks.title")}</h2>
          <ol>
            <li :for={
              {icon, i} <- Enum.with_index(~w(hero-square-2-stack hero-envelope-open hero-clock), 1)
            }>
              <div class="tm-step"><.icon name={icon} class="h-5 w-5" /></div>
              <h3>{t(@locale, "howItWorks.step#{i}.title")}</h3>
              <p>{t(@locale, "howItWorks.step#{i}.description")}</p>
            </li>
          </ol>
        </section>

        <section class="tm-learn" id="features">
          <div>
            <h2>{t(@locale, "features.title")}</h2>
            <p>{t(@locale, "whyChoose.subtitle")}</p>
          </div>
          <div>
            <details>
              <summary>{t(@locale, "seoContent.whatIsTitle")}</summary>
              <p>{t(@locale, "seoContent.whatIsContent")}</p>
              <p>{t(@locale, "seoContent.whatIsContent2")}</p>
              <h3>{t(@locale, "seoContent.benefitsTitle")}</h3>
              <ul>
                <li :for={i <- 1..5}>
                  <strong>{t(@locale, "seoContent.benefit#{i}")}</strong> {t(
                    @locale,
                    "seoContent.benefit#{i}Desc"
                  )}
                </li>
              </ul>
            </details>
            <details>
              <summary>{t(@locale, "compare.title")}</summary>
              <table>
                <thead>
                  <tr>
                    <th></th>
                    <th>{t(@locale, "compare.temp")}</th>
                    <th>{t(@locale, "compare.permanent")}</th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={key <- ~w(lifetime access storage account bestFor)}>
                    <th scope="row">{t(@locale, "compare." <> key)}</th>
                    <td>{t(@locale, "compare.#{key}Temp")}</td>
                    <td>{t(@locale, "compare.#{key}Perm")}</td>
                  </tr>
                </tbody>
              </table>
            </details>
            <details>
              <summary>
                {t(@locale, "useCases.title")} {t(@locale, "useCases.titleHighlight")}
              </summary>
              <p>{t(@locale, "useCases.subtitle")}</p>
              <ul>
                <li :for={i <- 1..6}>{t(@locale, "useCases.case#{i}")}</li>
              </ul>
            </details>
            <details id="under-the-hood">
              <summary>{t(@locale, "tech.title")}</summary>
              <div :for={key <- ~w(generation storage delivery limits logging abuse)}>
                <h3>{t(@locale, "tech.#{key}.title")}</h3>
                <p>{t(@locale, "tech.#{key}.description")}</p>
              </div>
              <a href={if @locale == "en", do: "/blog", else: "/#{@locale}/blog"}>
                {t(@locale, "tech.moreLink")} ↗
              </a>
            </details>
            <details>
              <summary>
                {t(@locale, "whyChoose.title")} {t(@locale, "whyChoose.titleHighlight")}?
              </summary>
              <div :for={
                key <-
                  ~w(features.privacy features.noSpam features.instant features.secure whyChoose.privacyFirst whyChoose.multiLanguage)
              }>
                <h3>{t(@locale, key <> ".title")}</h3>
                <p>{t(@locale, key <> ".description")}</p>
              </div>
            </details>
          </div>
        </section>

        <section id="faq" class="tm-learn">
          <div>
            <h2>{t(@locale, "faq.badge")}</h2>
            <a href={if @locale == "en", do: "/contact", else: "/#{@locale}/contact"}>
              Contact <.icon name="hero-arrow-up-right" class="h-4 w-4" />
            </a>
          </div>
          <div>
            <details :for={i <- 1..10}>
              <summary>{t(@locale, "faq.question#{i}")}</summary>
              <p>{t(@locale, "faq.answer#{i}")}</p>
            </details>
          </div>
        </section>
        <div class="tm-stats">
          <div :for={
            {value, key} <- [
              {number(@total_stats.generated), "inboxesCreated"},
              {number(@total_stats.received), "emailsDelivered"},
              {"10 min", "defaultLifetime"},
              {"30 " <> t(@locale, "specs.days"), "maxLifetime"}
            ]
          }>
            <strong>{value}</strong>
            {t(@locale, "specs." <> key)}
          </div>
        </div>
        <a class="tm-start" href="#top">
          <.icon name="hero-arrow-up" class="h-4 w-4" />{TempmailWeb.I18n.t(@locale, "home.yourEmail")}
        </a>
      </div>
    </div>
    """
  end

  defp t(locale, key), do: TempmailWeb.I18n.t(locale, "home." <> key)
  defp number(n), do: n |> Integer.to_string() |> String.replace(~r/(\d)(?=(\d{3})+$)/, "\\1,")
end
