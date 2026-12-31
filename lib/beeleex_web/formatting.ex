defmodule BeeleexWeb.Formatting do
  @moduledoc """
  Locale-specific presentation of exact billing values. English and locales
  without dedicated formatting retain the existing ISO and decimal displays.
  """

  alias BeeleexWeb.Gettext, as: Backend

  @doc "Localizes an exact decimal string without parsing it as a float."
  def decimal(value) when is_binary(value) do
    if french?() and value =~ ~r/\A[+-]?\d+(?:\.\d+)?\z/ do
      [whole | fraction] = String.split(value, ".", parts: 2)
      grouped = Regex.replace(~r/(?<=\d)(?=(?:\d{3})+\z)/, whole, "\u202F")
      Enum.join([grouped | fraction], ",")
    else
      value
    end
  end

  def decimal(value), do: value

  @doc "Separates a number from its currency label."
  def currency_space, do: if(french?(), do: "\u00A0", else: " ")

  @doc "Separates a number from the percent sign where the locale requires it."
  def percent_space, do: if(french?(), do: "\u00A0", else: "")

  @doc "Localizes an ISO date or timestamp, displaying offset timestamps in UTC."
  def date(value) when is_binary(value) do
    if french?() do
      with {:error, _} <- Date.from_iso8601(value),
           {:error, _} <- DateTime.from_iso8601(value) do
        format_naive(value)
      else
        {:ok, %Date{} = day} -> format_day(day)
        {:ok, timestamp, _offset} -> format_timestamp(timestamp) <> " UTC"
      end
    else
      value
    end
  end

  def date(value), do: value

  defp format_naive(value) do
    case NaiveDateTime.from_iso8601(value) do
      {:ok, timestamp} -> format_timestamp(timestamp)
      {:error, _} -> value
    end
  end

  defp format_day(day), do: Calendar.strftime(day, "%d/%m/%Y")

  defp format_timestamp(%DateTime{} = timestamp),
    do: timestamp |> DateTime.to_naive() |> format_timestamp()

  defp format_timestamp(timestamp) do
    time = timestamp |> NaiveDateTime.to_time() |> Time.to_iso8601() |> String.replace(".", ",")
    format_day(timestamp) <> " " <> time
  end

  defp french? do
    [language | _] = Backend |> Gettext.get_locale() |> String.split(["-", "_"], parts: 2)
    language == "fr"
  end
end
