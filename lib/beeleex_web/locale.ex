defmodule BeeleexWeb.Locale do
  @moduledoc """
  Selects the billing locale without changing the host's Gettext backends.
  """

  import Phoenix.Component, only: [assign: 3]

  alias BeeleexWeb.Gettext, as: Backend
  alias BeeleexWeb.Translations

  @doc "Captures a locale explicitly set by the host for the current process."
  def process_locale do
    # Gettext.get_locale/0 also returns the implicit global default. Only an
    # explicit selection should take precedence over Beeleex's configured default.
    Process.get(Gettext)
  end

  @doc "Applies the resolved locale before the billing LiveView renders."
  def on_mount(:default, params, session, socket) do
    locale =
      resolve(
        [
          host_locale(params, session, socket),
          session[session_key()],
          session["beeleex_request_session_locale"],
          process_locale(),
          session["beeleex_request_gettext_locale"],
          Application.get_env(:beeleex, :default_locale)
        ],
        Translations.known_locales()
      )

    Gettext.put_locale(Backend, locale)
    {:cont, assign(socket, :beeleex_locale, locale)}
  end

  @doc "Returns the Plug session key Beeleex reads for the host's locale."
  def session_key, do: to_string(Application.get_env(:beeleex, :locale_session_key, "locale"))

  defp host_locale(params, session, socket) do
    case Application.get_env(:beeleex, :locale_resolver) do
      {module, function} -> apply(module, function, [params, session, socket])
      nil -> nil
    end
  end

  defp resolve(candidates, locales) do
    Enum.find_value(candidates, "en", fn candidate ->
      candidate |> matching_locales(locales) |> List.first()
    end)
  end

  @doc "Returns matching catalog locales in exact-tag, then base-language order."
  def matching_locales(candidate, locales)
      when is_binary(candidate) and byte_size(candidate) <= 64 do
    if candidate =~ ~r/\A[a-zA-Z]{2,8}(?:[-_][a-zA-Z0-9]{1,8})*\z/ do
      candidate = normalize(candidate)
      [language | _] = String.split(candidate, "-", parts: 2)

      [candidate, language]
      |> Enum.uniq()
      |> Enum.flat_map(fn tag -> Enum.filter(locales, &(normalize(&1) == tag)) end)
    else
      []
    end
  end

  def matching_locales(_candidate, _locales), do: []

  defp normalize(locale), do: locale |> String.replace("_", "-") |> String.downcase()
end
