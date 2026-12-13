package com.bardia.vpn.utils;

import android.content.Context;

import com.bardia.vpn.logic.BardiaApplication;

public final class Str
{
	private Str()
	{
	}

	public static String get(int id, Object... args)
	{
		Context context = BardiaApplication.getContext();
		if (args == null || args.length == 0)
		{
			return context.getString(id);
		}
		return context.getString(id, args);
	}
}
