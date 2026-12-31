defmodule BeeleexWeb.Translations do
  @moduledoc """
  Billing translations with an optional host-owned Gettext overlay.

  Configure `:gettext_overrides` on `:beeleex` with a dedicated Gettext backend
  module. Its `default` and `errors` catalogs may override individual messages.
  Beeleex still extracts messages into its own catalogs.
  """

  alias BeeleexWeb.Gettext, as: Backend
  alias BeeleexWeb.Locale

  @doc "Translates and extracts a billing message in the default domain."
  defmacro gettext(msgid, bindings \\ []), do: translation_ast("default", msgid, bindings)

  @doc "Translates and extracts a billing message in the named domain."
  defmacro dgettext(domain, msgid, bindings \\ []), do: translation_ast(domain, msgid, bindings)

  @doc "Marks a dynamic billing message for extraction without translating it."
  defmacro dgettext_noop(domain, msgid), do: extract(domain, msgid)

  defp translation_ast(domain, msgid, bindings) do
    quote do
      BeeleexWeb.Translations.translate(
        unquote(domain),
        unquote(extract(domain, msgid)),
        unquote(bindings)
      )
    end
  end

  defp extract(domain, msgid) do
    quote do
      require Gettext.Macros

      Gettext.Macros.dgettext_noop_with_backend(
        BeeleexWeb.Gettext,
        unquote(domain),
        unquote(msgid)
      )
    end
  end

  @doc "Translates a runtime message, such as a validation error."
  def translate(domain, msgid, bindings \\ %{}) do
    bindings = Map.new(bindings)

    lookup(fn backend, locale -> backend.lgettext(locale, domain, nil, msgid, bindings) end) ||
      Gettext.with_locale(Backend, "en", fn ->
        Gettext.dgettext(Backend, domain, msgid, bindings)
      end)
  end

  @doc "Translates a runtime plural using the catalog's own plural rules."
  def plural(domain, msgid, msgid_plural, count, bindings) do
    bindings = Map.new(bindings)

    lookup(fn backend, locale ->
      backend.lngettext(locale, domain, nil, msgid, msgid_plural, count, bindings)
    end) ||
      Gettext.with_locale(Backend, "en", fn ->
        Gettext.dngettext(Backend, domain, msgid, msgid_plural, count, bindings)
      end)
  end

  @doc "Lists the locales available from the bundled and host catalogs."
  def known_locales do
    Enum.flat_map(backends(), &Gettext.known_locales/1) |> Enum.uniq()
  end

  defp lookup(translate) do
    locale = Gettext.get_locale(Backend)
    Enum.find_value(backends(), &lookup_backend(&1, locale, translate))
  end

  defp lookup_backend(backend, locale, translate) do
    locale
    |> Locale.matching_locales(Gettext.known_locales(backend))
    |> Enum.find_value(fn match ->
      case translate.(backend, match) do
        {:ok, text} -> text
        _missing -> nil
      end
    end)
  end

  defp backends do
    case Application.get_env(:beeleex, :gettext_overrides) do
      nil -> [Backend]
      overrides -> [overrides, Backend]
    end
  end
end
