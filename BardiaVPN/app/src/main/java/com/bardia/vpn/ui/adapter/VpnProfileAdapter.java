package com.bardia.vpn.ui.adapter;

import android.content.Context;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ArrayAdapter;
import android.widget.TextView;

import com.bardia.vpn.R;
import com.bardia.vpn.data.VpnProfile;

import java.util.Collections;
import java.util.Comparator;
import java.util.List;

public class VpnProfileAdapter extends ArrayAdapter<VpnProfile>
{
	public interface ActionListener
	{
		void onEdit(VpnProfile profile);

		void onShare(VpnProfile profile);

		void onDelete(VpnProfile profile);
	}

	private ActionListener actionListener;
	private String activeUuid;
	private android.content.res.ColorStateList nameColors;

	public void setActiveUuid(String uuid)
	{
		if (uuid == null ? activeUuid == null : uuid.equals(activeUuid))
		{
			return;
		}
		activeUuid = uuid;
		notifyDataSetChanged();
	}

	public void setActionListener(ActionListener listener)
	{
		this.actionListener = listener;
	}

	private final int resource;
	private final List<VpnProfile> items;
    private final java.util.Map<String, String> pings = new java.util.HashMap<>();

	public VpnProfileAdapter(Context context, int resource, List<VpnProfile> items)
	{
		super(context, resource, items);
		this.resource = resource;
		this.items = items;
		sortItems();
	}

    public void setPing(String uuid, String value)
    {
	     pings.put(uuid, value);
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
		View vpnProfileView;
		if (convertView != null)
		{
			vpnProfileView = convertView;
		}
		else
		{
			LayoutInflater inflater = LayoutInflater.from(getContext());
			vpnProfileView = inflater.inflate(resource, parent, false);
		}

		VpnProfile profile = getItem(position);

		TextView tv = vpnProfileView.findViewById(R.id.profile_item_name);
		if (nameColors == null)
		{
			nameColors = tv.getTextColors();
		}
		boolean active = activeUuid != null && activeUuid.equals(profile.getUUID().toString());
		tv.setText(active ? "\u25CF " + profile.getName() : profile.getName());
		if (active)
		{
			tv.setTextColor(0xFF4ADE80);
		}
		else
		{
			tv.setTextColor(nameColors);
		}

		tv = vpnProfileView.findViewById(R.id.profile_item_managed);
		tv.setVisibility(profile.isReadOnly() ? View.VISIBLE : View.GONE);

		tv = vpnProfileView.findViewById(R.id.profile_item_gateway);
		Integer port = profile.getPort();
		String endpoint = profile.getGateway();
		if (port != null && port > 0)
		{
			endpoint = endpoint + ":" + port;
		}
		tv.setText(endpoint);
         TextView pingView = vpnProfileView.findViewById(R.id.profile_item_ping);
if (pingView != null)
{
	String ping = pings.get(profile.getUUID().toString());
	if (ping == null)
	{
		pingView.setText("—");
		pingView.setTextColor(0x99FFFFFF);
	}
	else if (ping.endsWith("ms"))
	{
		pingView.setText(ping);
		pingView.setTextColor(0xFF4ADE80);
	}
	else
	{
		pingView.setText(ping);
		pingView.setTextColor(0xFFEF4444);
	}
}
		tv = vpnProfileView.findViewById(R.id.profile_item_username);
		tv.setVisibility(View.GONE);

		tv = vpnProfileView.findViewById(R.id.profile_item_certificate);
		tv.setVisibility(View.GONE);

		final VpnProfile itemProfile = profile;
		com.bardia.vpn.ui.widget.UiStyle.bindActions(vpnProfileView, true, !profile.isReadOnly(),
			new com.bardia.vpn.ui.widget.UiStyle.CardActions()
			{
				@Override
				public void onEdit()
				{
					if (actionListener != null)
					{
						actionListener.onEdit(itemProfile);
					}
				}

				@Override
				public void onShare()
				{
					if (actionListener != null)
					{
						actionListener.onShare(itemProfile);
					}
				}

				@Override
				public void onDelete()
				{
					if (actionListener != null)
					{
						actionListener.onDelete(itemProfile);
					}
				}
			});

		return vpnProfileView;
	}

	@Override
	public void notifyDataSetChanged()
	{
		sortItems();
		super.notifyDataSetChanged();
	}

	private void sortItems()
{
	Collections.sort(this.items, new Comparator<VpnProfile>()
	{
		@Override
		public int compare(VpnProfile lhs, VpnProfile rhs)
		{
			int c = Integer.compare(pingScore(lhs), pingScore(rhs));
			if (c != 0)
			{
				return c;
			}
			return lhs.getName().compareToIgnoreCase(rhs.getName());
		}
	});
}

private int pingScore(VpnProfile profile)
{
	String ping = pings.get(profile.getUUID().toString());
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
