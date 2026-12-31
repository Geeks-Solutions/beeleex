defmodule BeeleexWeb.GettextTest do
  use ExUnit.Case, async: true

  alias BeeleexWeb.Gettext, as: Backend
  alias Expo.Message

  @catalog_dir Path.expand("../../priv/gettext", __DIR__)

  test "ships the French UI and validation domains" do
    Gettext.put_locale(Backend, "fr")

    assert Gettext.gettext(Backend, "Page %{page} of %{count}", page: 2, count: 3) ==
             "Page 2 sur 3"

    assert Gettext.dgettext(Backend, "errors", "can't be blank") == "ne peut pas être vide"
  end

  test "falls back to the source message if a translation is missing" do
    Gettext.put_locale(Backend, "fr")

    assert Gettext.gettext(Backend, "Message without a catalog entry") ==
             "Message without a catalog entry"
  end

  test "French catalogs cover every extracted message with the correct bindings" do
    for template <- Path.wildcard(Path.join(@catalog_dir, "*.pot")) do
      domain = Path.basename(template, ".pot")
      catalog = Path.join(@catalog_dir, "fr/LC_MESSAGES/#{domain}.po")
      sources = Expo.PO.parse_file!(template).messages
      translations = Expo.PO.parse_file!(catalog).messages

      assert Enum.sort(Enum.map(translations, &Message.key/1)) ==
               Enum.sort(Enum.map(sources, &Message.key/1)),
             "Sync the French #{domain} catalog with its template"

      for entry <- translations do
        refute Message.has_flag?(entry, "fuzzy"), "Fuzzy translation for #{inspect(entry.msgid)}"
        check_translation(entry)
      end
    end
  end

  defp check_translation(%Message.Singular{msgid: source, msgstr: translation}) do
    check_bindings(source, translation)
  end

  defp check_translation(%Message.Plural{} = entry) do
    forms = Gettext.Plural.nplurals("fr")
    assert Enum.sort(Map.keys(entry.msgstr)) == Enum.to_list(0..(forms - 1))

    for {index, translation} <- entry.msgstr do
      source = if index == 0, do: entry.msgid, else: entry.msgid_plural
      check_bindings(source, translation)
    end
  end

  defp check_bindings(source, translation) do
    source = IO.iodata_to_binary(source)
    translation = IO.iodata_to_binary(translation)
    refute String.trim(translation) == "", "Missing French translation for #{inspect(source)}"
    assert bindings(translation) == bindings(source), "Wrong bindings for #{inspect(source)}"
  end

  defp bindings(text) do
    ~r/%\{[^}]+\}/
    |> Regex.scan(text)
    |> MapSet.new()
  end
end
