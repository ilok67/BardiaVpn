package com.bardia.vpn.ui;

import android.content.Context;
import android.net.Uri;
import android.util.Base64;

import org.json.JSONArray;
import org.json.JSONObject;
import com.bardia.vpn.data.VpnProfile;
import com.bardia.vpn.data.VpnProfileDataSource;
import com.bardia.vpn.data.VpnProfileSource;
import com.bardia.vpn.data.VpnType;
import com.bardia.vpn.security.LocalCertificateStore;
import com.bardia.vpn.utils.Constants;
import com.bardia.vpn.awg.AwgProfileListFragment;
import com.bardia.vpn.awg.AwgProfileStore;
import com.bardia.vpn.v2ray.V2RayProfileStore;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.UUID;

import androidx.localbroadcastmanager.content.LocalBroadcastManager;

public final class ProfileBackup
{
	private static final String V2RAY_CHANGED = "com.bardia.vpn.V2RAY_PROFILES_CHANGED";

	private ProfileBackup() {}

	public static int export(Context context, Uri uri) throws Exception
	{
		VpnProfileDataSource db = new VpnProfileSource(context);
		db.open();
		try
		{
			List<VpnProfile> all = db.getAllVpnProfiles();
			LocalCertificateStore certs = new LocalCertificateStore();
			JSONArray arr = new JSONArray();
			for (VpnProfile p : all)
			{
				JSONObject o = new JSONObject();
				o.put("uuid", p.getUUID().toString());
				o.put("name", p.getName());
				o.put("gateway", p.getGateway());
				if (p.getPort() != null) o.put("port", p.getPort());
				o.put("vpn_type", p.getVpnType().getIdentifier());
				o.put("username", p.getUsername());
				o.put("password", p.getPassword());
				if (p.getSplitTunneling() != null) o.put("split", p.getSplitTunneling());
				String remoteId = p.getRemoteId();
				if (remoteId != null && !remoteId.isEmpty())
				{
					o.put("remote_id", remoteId);
				}
				String alias = p.getCertificateAlias();
				if (alias != null)
				{
					X509Certificate cert = certs.getCertificate(alias);
					if (cert != null)
					{
						o.put("cert", Base64.encodeToString(cert.getEncoded(), Base64.NO_WRAP));
					}
				}
				arr.put(o);
			}
			JSONArray links = new JSONArray();
			for (String link : new V2RayProfileStore(context).load())
			{
				if (link != null && !link.isEmpty())
				{
					links.put(link);
				}
			}
			JSONArray awgArr = new JSONArray();
			for (JSONObject awg : new AwgProfileStore(context).load())
			{
				awgArr.put(awg);
			}
			JSONObject root = new JSONObject();
			root.put("version", 3);
			root.put("profiles", arr);
			root.put("links", links);
			root.put("awg", awgArr);
			try (OutputStream out = context.getContentResolver().openOutputStream(uri))
			{
				out.write(root.toString().getBytes(StandardCharsets.UTF_8));
			}
			return all.size() + links.length() + awgArr.length();
		}
		finally
		{
			db.close();
		}
	}

	public static int restore(Context context, Uri uri) throws Exception
	{
		String json;
		try (InputStream in = context.getContentResolver().openInputStream(uri))
		{
			ByteArrayOutputStream buffer = new ByteArrayOutputStream();
			byte[] buf = new byte[8192];
			int n;
			while ((n = in.read(buf)) != -1)
			{
				buffer.write(buf, 0, n);
			}
			json = new String(buffer.toByteArray(), StandardCharsets.UTF_8);
		}
		JSONObject root = new JSONObject(json);
		int ike = restoreIke(context, root.optJSONArray("profiles"));
		int box = restoreLinks(context, root.optJSONArray("links"));
		int awg = restoreAwg(context, root.optJSONArray("awg"));
		return ike + box + awg;
	}

	private static int restoreIke(Context context, JSONArray arr)
	{
		if (arr == null)
		{
			return 0;
		}
		VpnProfileDataSource db = new VpnProfileSource(context);
		db.open();
		LocalCertificateStore certs = new LocalCertificateStore();
		CertificateFactory cf;
		try
		{
			cf = CertificateFactory.getInstance("X.509");
		}
		catch (Exception e)
		{
			db.close();
			return 0;
		}
		ArrayList<String> uuids = new ArrayList<>();
		try
		{
			for (int i = 0; i < arr.length(); i++)
			{
				try
				{
					JSONObject o = arr.getJSONObject(i);
					VpnProfile p = new VpnProfile();
					String uuidStr = o.optString("uuid", "");
					p.setUUID(uuidStr.isEmpty() ? UUID.randomUUID() : UUID.fromString(uuidStr));
					p.setName(o.optString("name", ""));
					p.setGateway(o.optString("gateway", ""));
					if (o.has("port")) p.setPort(o.getInt("port"));
					p.setVpnType(VpnType.fromIdentifier(o.optString("vpn_type", "ikev2-eap")));
					p.setUsername(o.optString("username", null));
					p.setPassword(o.optString("password", null));
					if (o.has("split")) p.setSplitTunneling(o.getInt("split"));
					String remoteId = o.optString("remote_id", "");
					if (!remoteId.isEmpty())
					{
						p.setRemoteId(remoteId);
					}
					if (o.has("cert"))
					{
						byte[] der = Base64.decode(o.getString("cert"), Base64.DEFAULT);
						X509Certificate cert = (X509Certificate) cf.generateCertificate(new ByteArrayInputStream(der));
						certs.addCertificate(cert);
						p.setCertificateAlias(certs.getCertificateAlias(cert));
					}
					VpnProfile existing = db.getVpnProfile(p.getUUID());
					if (existing != null)
					{
						p.setDataSource(existing.getDataSource());
						db.updateVpnProfile(p);
					}
					else
					{
						db.insertProfile(p);
					}
					uuids.add(p.getUUID().toString());
				}
				catch (Exception e)
				{
					android.util.Log.w("ProfileBackup", "skipped profile " + i + ": " + e.getMessage());
				}
			}
		}
		finally
		{
			db.close();
		}
		if (!uuids.isEmpty())
		{
			android.content.Intent intent = new android.content.Intent(Constants.VPN_PROFILES_CHANGED);
			intent.putExtra(Constants.VPN_PROFILES_MULTIPLE, uuids.toArray(new String[0]));
			LocalBroadcastManager.getInstance(context).sendBroadcast(intent);
		}
		return uuids.size();
	}

	private static int restoreAwg(Context context, JSONArray arr)
	{
		if (arr == null || arr.length() == 0)
		{
			return 0;
		}
		AwgProfileStore store = new AwgProfileStore(context);
		List<JSONObject> existing = store.load();
		HashSet<String> seen = new HashSet<>();
		for (JSONObject p : existing)
		{
			seen.add(p.optString("host") + "|" + p.optString("client_priv_key"));
		}
		int added = 0;
		for (int i = 0; i < arr.length(); i++)
		{
			JSONObject p = arr.optJSONObject(i);
			if (p == null)
			{
				continue;
			}
			String key = p.optString("host") + "|" + p.optString("client_priv_key");
			if (p.optString("host").isEmpty() || !seen.add(key))
			{
				continue;
			}
			try
			{
				if (!p.has("id"))
				{
					p.put("id", UUID.randomUUID().toString());
				}
			}
			catch (Exception ignored)
			{
			}
			existing.add(p);
			added++;
		}
		if (added > 0)
		{
			store.save(existing);
			LocalBroadcastManager.getInstance(context).sendBroadcast(new android.content.Intent(AwgProfileListFragment.PROFILES_CHANGED));
		}
		return added;
	}

	private static int restoreLinks(Context context, JSONArray arr)
	{
		if (arr == null || arr.length() == 0)
		{
			return 0;
		}
		V2RayProfileStore store = new V2RayProfileStore(context);
		List<String> existing = store.load();
		HashSet<String> seen = new HashSet<>(existing);
		int added = 0;
		for (int i = 0; i < arr.length(); i++)
		{
			String link = arr.optString(i, "").trim();
			if (!link.isEmpty() && seen.add(link))
			{
				existing.add(link);
				added++;
			}
		}
		if (added > 0)
		{
			store.save(existing);
			LocalBroadcastManager.getInstance(context).sendBroadcast(new android.content.Intent(V2RAY_CHANGED));
		}
		return added;
	}
}
