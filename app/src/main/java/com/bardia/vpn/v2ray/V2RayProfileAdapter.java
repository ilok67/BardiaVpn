package com.bardia.vpn.v2ray;

import android.content.Context;
import android.content.res.ColorStateList;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ArrayAdapter;
import android.widget.TextView;

import com.bardia.vpn.R;

import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

public class V2RayProfileAdapter extends ArrayAdapter<String>
{
	public interface ActionListener
	{
		void onEdit(String link);

		void onShare(String link);

		void onDelete(String link);
	}

	private ActionListener actionListener;

	public void setActionListener(ActionListener listener)
	{
		this.actionListener = listener;
	}

	private final List<String> items;
	private final Map<String, String> pings = new HashMap<String, String>();
	private ColorStateList nameColors;

	public V2RayProfileAdapter(Context context, List<String> items)
	{
		super(context, R.layout.profile_list_item, items);
		this.items = items;
		sortItems();
	}

	public void setPing(String link, String value)
	{
		pings.put(link, value);
		notifyDataSetChanged();
	}

	public void clearPings()
	{
		pings.clear();
		notifyDataSetChanged();
	}

	public boolean hasMsPing(String key)
	{
		String ping = pings.get(key);
		return ping != null && ping.endsWith("ms");
	}

	public boolean isPingFinished()
	{
		if (pings.isEmpty())
		{
			return false;
		}
		String running = getContext().getString(R.string.ping_running);
		for (String value : pings.values())
		{
			if (running.equals(value))
			{
				return false;
			}
		}
		return true;
	}

	@Override
	public View getView(int position, View convertView, ViewGroup parent)
	{
		View view = convertView;
		if (view == null)
		{
			view = LayoutInflater.from(getContext()).inflate(R.layout.profile_list_item, parent, false);
		}

		String link = getItem(position);
		V2RayConfigBuilder.Info info = V2RayConfigBuilder.info(link);
		boolean active = link.equals(SingBoxVpnService.getLink()) && SingBoxVpnService.isRunning();

		TextView name = view.findViewById(R.id.profile_item_name);
		if (nameColors == null)
		{
			nameColors = name.getTextColors();
		}
		name.setText(active ? "\u25CF " + info.name : info.name);
		if (active)
		{
			name.setTextColor(0xFF4ADE80);
		}
		else
		{
			name.setTextColor(nameColors);
		}

		TextView detail = view.findViewById(R.id.profile_item_managed);
		detail.setText(info.summary);
		detail.setVisibility(info.summary.isEmpty() ? View.GONE : View.VISIBLE);

		TextView gateway = view.findViewById(R.id.profile_item_gateway);
		gateway.setText(info.port > 0 ? info.host + ":" + info.port : info.host);

	TextView pingView = view.findViewById(R.id.profile_item_ping);
if (pingView != null)
{
    String ping = pings.get(link);
    String running = getContext().getString(R.string.ping_running);
    String timeout = getContext().getString(R.string.ping_timeout);

    if (ping == null)
    {
        pingView.setText("\u2014");
        pingView.setTextColor(0x99FFFFFF);
    }
    else if (running.equals(ping))
    {
        pingView.setText(ping);
        pingView.setTextColor(0xFFFFA000);
    }
    else if (ping.endsWith("ms"))
    {
        pingView.setText(ping);
        pingView.setTextColor(0xFF4ADE80);
    }
    else if (timeout.equals(ping))
    {
        pingView.setText(ping);
        pingView.setTextColor(0xFFEF4444);
    }
    else
    {
        pingView.setText(ping);
        pingView.setTextColor(0x99FFFFFF);
    }
}
		view.findViewById(R.id.profile_item_username).setVisibility(View.GONE);
		view.findViewById(R.id.profile_item_certificate).setVisibility(View.GONE);
		final String itemLink = link;
		com.bardia.vpn.ui.widget.UiStyle.bindActions(view, true, true, new com.bardia.vpn.ui.widget.UiStyle.CardActions()
		{
			@Override
			public void onEdit()
			{
				if (actionListener != null)
				{
					actionListener.onEdit(itemLink);
				}
			}

			@Override
			public void onShare()
			{
				if (actionListener != null)
				{
					actionListener.onShare(itemLink);
				}
			}

			@Override
			public void onDelete()
			{
				if (actionListener != null)
				{
					actionListener.onDelete(itemLink);
				}
			}
		});
		return view;
	}

	@Override
	public void notifyDataSetChanged()
	{
		sortItems();
		super.notifyDataSetChanged();
	}

	private void sortItems()
	{
		Collections.sort(items, new Comparator<String>()
		{
			@Override
			public int compare(String lhs, String rhs)
			{
				int c = Integer.compare(pingScore(lhs), pingScore(rhs));
				if (c != 0)
				{
					return c;
				}
				return V2RayConfigBuilder.name(lhs).compareToIgnoreCase(V2RayConfigBuilder.name(rhs));
			}
		});
	}

	private int pingScore(String link)
	{
		String ping = pings.get(link);
		if (ping == null)
		{
			return Integer.MAX_VALUE - 1;
		}
		if (ping.endsWith("ms"))
		{
			try
			{
				return Integer.parseInt(ping.replace(" ms", "").trim());
			}
			catch (NumberFormatException e)
			{
				return Integer.MAX_VALUE;
			}
		}
		return Integer.MAX_VALUE;
	}
}
